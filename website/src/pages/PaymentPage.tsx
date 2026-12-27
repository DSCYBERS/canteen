import { useState } from 'react';
import { motion } from 'framer-motion';
import {
  ShieldCheck,
  Upload,
  Download,
  CheckCircle2,
  Send,
  ScanLine,
  AlertTriangle,
  Loader2,
} from 'lucide-react';
import { isBackendApiConfigured } from '../lib/supabase';
import { useCartStore } from '../stores/cartStore';
import { submitCheckoutOrder, submitPaymentEvidence } from '../services/canteenApi';
import { CountUpPrice, FormValidityTick } from '../components/MotionPrimitives';

interface Props {
  onOrderCreated: (tokenCode: string, trackingKey?: string) => void;
}

interface ClientOcrPreview {
  text: string;
  confidence: number;
  extractedInr: number | null;
  extractedUtr: string;
  paymentApp: string;
  statusVisible: boolean;
  timestampVisible: boolean;
  recipientVisible: boolean;
}

function parseClientOcr(rawText: string, confidence: number, expectedInr: number): ClientOcrPreview {
  const text = rawText.replace(/\r/g, '\n');
  const candidates: number[] = [];
  const regexes = [
    /(?:₹|rs\.?|inr)\s*([0-9]{1,5}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)/gi,
    /(?:^|\s)[?FT]\s*([0-9]{1,5}(?:\.[0-9]{2})?)(?=\s|$)/gm,
    /\b([0-9]{1,5}\.[0-9]{2})\b/g,
  ];
  for (const re of regexes) {
    for (const m of text.matchAll(re)) {
      const val = Number(m[1].replace(/,/g, ''));
      if (Number.isFinite(val) && val >= 5 && val <= 50000) {
        candidates.push(Math.round(val));
      }
    }
  }
  const extractedInr =
    candidates.length === 0
      ? null
      : candidates.includes(expectedInr)
        ? expectedInr
        : candidates[0];

  let extractedUtr = '';
  const utrExplicit = text.match(
    /(?:utr|upi\s*(?:ref(?:\s*no\.?)?|transaction\s*id|txn\s*id|id)|ref(?:erence)?\s*(?:no\.?|id)|txn\s*id)[:\s#-]*([A-Z0-9][A-Z0-9\s-]{8,28})/i
  );
  if (utrExplicit) {
    const cleaned = utrExplicit[1].replace(/[\s-]+/g, '').match(/^[A-Z0-9]{10,24}/);
    if (cleaned) extractedUtr = cleaned[0].toUpperCase();
  }
  if (!extractedUtr) {
    const spacedTwelve = text.match(/\b(\d{4}\s*\d{4}\s*\d{4})\b/);
    if (spacedTwelve) extractedUtr = spacedTwelve[1].replace(/\s+/g, '');
  }

  let paymentApp = 'UPI App';
  if (/google\s*pay|gpay|tez|okaxis|okicici|oksbi|okhdfcbank/i.test(text)) paymentApp = 'Google Pay';
  else if (/phonepe|ybl|ibl|axl/i.test(text)) paymentApp = 'PhonePe';
  else if (/paytm|paytmqr|ptyes|ptaxis/i.test(text)) paymentApp = 'Paytm';
  else if (/bhim/i.test(text)) paymentApp = 'BHIM';

  const statusVisible = /\b(successful|completed|paid|money\s*sent|sent\s*successfully|transfer\s*successful)\b/i.test(text);
  const timestampVisible = /\b(\d{1,2}:\d{2}|\d{1,2}\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)|\d{1,2}[/-]\d{1,2}[/-]\d{2,4})\b/i.test(text);
  const recipientVisible = /smart\s*canteen|swaminarayan|@/i.test(text);

  return {
    text,
    confidence: Math.round(confidence),
    extractedInr,
    extractedUtr,
    paymentApp,
    statusVisible,
    timestampVisible,
    recipientVisible,
  };
}

/**
 * Preprocesses UPI screenshots (dark-mode auto-inversion + grayscale contrast stretch + upscaling)
 * to dramatically improve Tesseract.js accuracy on real phone screenshots.
 */
async function preprocessScreenshotForOcr(imageUrl: string): Promise<string> {
  return new Promise((resolve) => {
    const img = new Image();
    img.onload = () => {
      try {
        const targetW = Math.min(1600, Math.max(1000, img.naturalWidth));
        const scale = targetW / Math.max(1, img.naturalWidth);
        const targetH = Math.max(1, Math.round(img.naturalHeight * scale));
        const canvas = document.createElement('canvas');
        canvas.width = targetW;
        canvas.height = targetH;
        const ctx = canvas.getContext('2d');
        if (!ctx) {
          resolve(imageUrl);
          return;
        }
        ctx.drawImage(img, 0, 0, targetW, targetH);
        const imgData = ctx.getImageData(0, 0, targetW, targetH);
        const d = imgData.data;

        let lumaSum = 0;
        const totalPixels = d.length / 4;
        for (let i = 0; i < d.length; i += 4) {
          const luma = 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
          lumaSum += luma;
        }
        const isDarkMode = lumaSum / Math.max(1, totalPixels) < 120;

        for (let i = 0; i < d.length; i += 4) {
          let luma = 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
          if (isDarkMode) luma = 255 - luma;
          // Contrast stretch around midpoint 128
          const contrasted = Math.min(255, Math.max(0, (luma - 128) * 1.35 + 128));
          d[i] = contrasted;
          d[i + 1] = contrasted;
          d[i + 2] = contrasted;
        }
        ctx.putImageData(imgData, 0, 0);
        resolve(canvas.toDataURL('image/png'));
      } catch {
        resolve(imageUrl);
      }
    };
    img.onerror = () => resolve(imageUrl);
    img.src = imageUrl;
  });
}

function fileToBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result || ''));
    reader.onerror = () => reject(new Error('Could not read screenshot file.'));
    reader.readAsDataURL(file);
  });
}

export function PaymentPage({ onOrderCreated }: Props) {
  const { items, selectedSlotId, identity, totalInr, totalPaise, clearCart, recordRecentToken } = useCartStore();
  const [utr, setUtr] = useState('');
  const [previewUrl, setPreviewUrl] = useState<string | null>(null);
  const [fileName, setFileName] = useState('');
  const [imageBase64, setImageBase64] = useState('');
  const [ocrScanning, setOcrScanning] = useState(false);
  const [ocrPreview, setOcrPreview] = useState<ClientOcrPreview | null>(null);
  const [processingStage, setProcessingStage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [sent, setSent] = useState(false);
  const utrValid = utr.replace(/\s+/g, '').length >= 10;

  const total = totalInr();
  const paise = totalPaise();

  async function handleFileSelect(file: File) {
    const allowed = ['image/png', 'image/jpeg', 'image/webp'];
    if (!allowed.includes(file.type)) {
      setError('Only PNG, JPEG, or WebP screenshots are accepted.');
      return;
    }
    if (file.size <= 0 || file.size > 5 * 1024 * 1024) {
      setError('Screenshot must be smaller than 5 MB.');
      return;
    }
    const buf = await file.slice(0, 12).arrayBuffer();
    const b = new Uint8Array(buf);
    const isPng = b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47;
    const isJpeg = b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;
    const isWebp =
      b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 &&
      b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50;
    if (!isPng && !isJpeg && !isWebp) {
      setError('Invalid image file content. Please upload a real screenshot.');
      return;
    }

    setError(null);
    setFileName(file.name);
    const objUrl = URL.createObjectURL(file);
    setPreviewUrl(objUrl);
    const b64 = await fileToBase64(file);
    setImageBase64(b64);

    // Run preprocessed client-side Tesseract.js OCR preview (authoritative screening still runs on backend)
    setOcrScanning(true);
    setProcessingStage('Enhancing screenshot & reading payment information...');
    try {
      const processedUrl = await preprocessScreenshotForOcr(objUrl);
      const { createWorker } = await import('tesseract.js');
      const worker = await createWorker('eng');
      const res = await worker.recognize(processedUrl);
      await worker.terminate();
      const parsed = parseClientOcr(res.data.text || '', res.data.confidence || 0, total);
      setOcrPreview(parsed);
      if (parsed.extractedUtr) {
        setUtr(parsed.extractedUtr);
      }
    } catch {
      setOcrPreview(null);
    } finally {
      setOcrScanning(false);
      setProcessingStage(null);
    }
  }

  async function handleSubmit() {
    setError(null);
    if (!selectedSlotId) {
      setError('Select an open pickup slot first.');
      return;
    }
    if (!imageBase64) {
      setError('Please upload your UPI payment screenshot.');
      return;
    }
    if (utr.replace(/\s+/g, '').length < 10) {
      setError('Enter or verify the 12-digit UPI UTR / Transaction Reference.');
      return;
    }

    setSubmitting(true);
    try {
      setProcessingStage('Uploading screenshot...');
      const orderRes = await submitCheckoutOrder({
        identity,
        slotId: selectedSlotId,
        items,
        utrReference: utr.trim().toUpperCase(),
      });

      if (orderRes.trackingKey) {
        setProcessingStage('Checking amount, reference, and payment date & time...');
        await submitPaymentEvidence({
          tokenCode: orderRes.tokenCode,
          trackingKey: orderRes.trackingKey,
          utrReference: utr.trim().toUpperCase(),
          imageBase64,
          ocrText: ocrPreview?.text || '',
          ocrConfidence: ocrPreview?.confidence || 0,
          expectedTotalPaise: paise,
        }).catch(() => {
          // Order is created; evidence screening fallback still keeps order in PAYMENT_UNDER_REVIEW
        });
      }

      setProcessingStage('Payment evidence received. Awaiting payment confirmation.');
      recordRecentToken({
        tokenCode: orderRes.tokenCode,
        trackingKey: orderRes.trackingKey,
        slotLabel: orderRes.slotLabel || selectedSlotId,
        totalInr: total,
        itemsSummary: items.map((i) => `${i.quantity}x ${i.item.name}`).join(', '),
      });
      clearCart();
      setSent(true);
      window.setTimeout(() => onOrderCreated(orderRes.tokenCode, orderRes.trackingKey), 700);
    } catch (e) {
      setProcessingStage(null);
      setError(e instanceof Error ? e.message : 'Order submission failed.');
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="space-y-4 pb-28">
      <div className="flex gap-3 rounded-2xl border border-forest/15 bg-white p-4 text-forest shadow-soft">
        <ShieldCheck className="h-5 w-5 shrink-0 text-brandGreen" />
        <div className="text-xs leading-relaxed">
          <p className="font-bold">Gateway-Free UPI Payment &amp; Evidence Screening</p>
          <p className="text-forest/75">
            Scan the Google Pay QR below, pay the exact amount, and upload your screenshot. Automated OCR screens
            amount, UTR, timestamp, and recipient; an authorized cashier confirms receipt before kitchen release.
          </p>
        </div>
      </div>

      {/* Existing Google Pay Merchant QR Code */}
      <section className="rounded-card bg-white p-5 text-center shadow-soft ring-1 ring-forest/10">
        <p className="text-xs font-bold uppercase tracking-wider text-orange">Scan &amp; Pay Exact Amount</p>
        <p className="mt-1 text-3xl font-extrabold text-forest">
          <CountUpPrice value={total} />
        </p>
        <p className="text-[11px] font-medium text-forest/60">
          Authoritative backend total: {paise} paise · Google Pay · PhonePe · Paytm · BHIM
        </p>

        <div className="mx-auto mt-4 w-fit rounded-3xl border border-forest/10 bg-white p-3 shadow-sm">
          <img
            src="/assets/payment/upi_qr.png"
            alt="Swaminarayan University Smart Canteen Google Pay UPI Payment QR Code"
            className="h-56 w-56 rounded-2xl object-contain"
          />
        </div>

        <a
          href="/assets/payment/upi_qr.png"
          download="smart-canteen-upi-qr.png"
          className="mt-4 inline-flex min-h-[42px] items-center gap-1.5 rounded-xl bg-sage px-4 text-xs font-bold text-forest transition active:scale-95"
        >
          <Download className="h-4 w-4" /> Save Payment QR
        </a>
      </section>

      <section className="space-y-3 rounded-card bg-white p-4 shadow-soft ring-1 ring-forest/10">
        <div className="flex items-center justify-between">
          <h2 className="text-base font-bold text-forest">Upload Payment Screenshot</h2>
          <span className="inline-flex items-center gap-1 rounded-full bg-creamDeep px-2.5 py-1 text-[10px] font-bold text-forest">
            <ScanLine className="h-3 w-3 text-brandGreen" /> Auto OCR
          </span>
        </div>

        <label className="flex min-h-[104px] cursor-pointer flex-col items-center justify-center rounded-2xl border border-dashed border-forest/25 bg-cream p-4 text-center transition hover:border-forest">
          {previewUrl ? (
            <div className="flex items-center gap-3">
              <img
                src={previewUrl}
                alt="Uploaded UPI payment receipt preview"
                className="h-16 w-16 rounded-xl object-cover ring-1 ring-forest/15"
              />
              <div className="text-left">
                <p className="inline-flex items-center gap-1 text-xs font-bold text-forest">
                  {ocrScanning ? (
                    <>
                      <Loader2 className="h-3.5 w-3.5 animate-spin text-orange" /> Reading payment information...
                    </>
                  ) : (
                    <>
                      <CheckCircle2 className="h-3.5 w-3.5 text-emerald-700" /> Screenshot uploaded
                    </>
                  )}
                </p>
                <p className="max-w-[180px] truncate text-[11px] text-forest/65">{fileName}</p>
              </div>
            </div>
          ) : (
            <>
              <Upload className="h-5 w-5 text-forest" />
              <span className="mt-1 text-xs font-semibold text-forest">
                Upload UPI screenshot (PNG, JPEG, WebP · max 5 MB)
              </span>
              <span className="mt-0.5 text-[11px] text-forest/60">
                Automatic amount, date, time and UTR detection
              </span>
            </>
          )}
          <input
            type="file"
            accept="image/png,image/jpeg,image/webp"
            className="hidden"
            onChange={(e) => {
              const f = e.target.files?.[0];
              if (f) void handleFileSelect(f);
            }}
          />
        </label>

        {ocrPreview && (
          <div className="space-y-2 rounded-2xl border border-forest/10 bg-cream/70 p-3 text-xs">
            <div className="flex items-center justify-between font-bold text-forest">
              <span>Smart Canteen Payment Scanner</span>
              <span className="text-[11px] text-brandGreen">
                {ocrPreview.paymentApp} · {ocrPreview.confidence}% OCR
              </span>
            </div>
            <div className="grid grid-cols-2 gap-1.5 text-[11px]">
              <div className="rounded-lg bg-white px-2.5 py-1.5">
                <span className="text-forest/60">Expected:</span>{' '}
                <strong className="text-forest">₹{total}</strong>
              </div>
              <div className="rounded-lg bg-white px-2.5 py-1.5">
                <span className="text-forest/60">Extracted:</span>{' '}
                <strong className={ocrPreview.extractedInr === total ? 'text-emerald-700' : 'text-orange'}>
                  {ocrPreview.extractedInr !== null ? `₹${ocrPreview.extractedInr}` : 'Review needed'}
                </strong>
              </div>
            </div>
            <div className="flex flex-wrap gap-1.5 text-[10px] font-bold">
              <span className={`rounded-full px-2 py-0.5 ${ocrPreview.extractedInr === total ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-900'}`}>
                Amount {ocrPreview.extractedInr === total ? 'matched' : 'check'}
              </span>
              <span className={`rounded-full px-2 py-0.5 ${ocrPreview.statusVisible ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-900'}`}>
                Status {ocrPreview.statusVisible ? 'visible' : 'review'}
              </span>
              <span className={`rounded-full px-2 py-0.5 ${ocrPreview.timestampVisible ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-900'}`}>
                Timestamp {ocrPreview.timestampVisible ? 'detected' : 'review'}
              </span>
              <span className={`rounded-full px-2 py-0.5 ${ocrPreview.recipientVisible ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-900'}`}>
                Recipient {ocrPreview.recipientVisible ? 'detected' : 'review'}
              </span>
            </div>
            <p className="text-[10px] text-forest/65">
              Screening is preliminary — actual cashier bank confirmation is required before kitchen release.
            </p>
          </div>
        )}

        <div className="relative">
          <input
            value={utr}
            onChange={(e) => setUtr(e.target.value.replace(/[^a-zA-Z0-9]/g, '').toUpperCase().slice(0, 24))}
            placeholder="12-digit UPI UTR / Transaction Reference"
            className="min-h-[48px] w-full rounded-xl border border-forest/15 px-3 pr-10 text-sm outline-none focus:border-forest"
          />
          <span className="absolute right-3 top-1/2 -translate-y-1/2">
            <FormValidityTick valid={utrValid} />
          </span>
        </div>

        {processingStage && (
          <div className="flex items-center gap-2 rounded-xl bg-creamDeep px-3 py-2 text-xs font-semibold text-forest">
            <Loader2 className="h-3.5 w-3.5 animate-spin text-brandGreen" />
            <span>{processingStage}</span>
          </div>
        )}

        {!isBackendApiConfigured && (
          <p className="flex items-center gap-1.5 text-xs font-semibold text-orange">
            <AlertTriangle className="h-3.5 w-3.5 shrink-0" />
            Configure VITE_API_BASE_URL to submit live payment evidence.
          </p>
        )}
        {error && <p className="text-xs font-semibold text-red-700">{error}</p>}

        <motion.button
          whileTap={{ scale: 0.97 }}
          disabled={submitting || sent || !isBackendApiConfigured}
          onClick={() => void handleSubmit()}
          className={`flex min-h-[52px] w-full items-center justify-center gap-2 rounded-2xl text-sm font-bold transition disabled:bg-forest/25 disabled:text-white ${
            sent ? 'bg-brandGreen text-white' : 'bg-forest text-lime'
          }`}
        >
          {sent ? (
            <>
              <CheckCircle2 className="h-4 w-4" /> Evidence Received · Opening Tracker
            </>
          ) : submitting ? (
            'Analyzing & Submitting…'
          ) : (
            <>
              <Send className="h-4 w-4" /> Submit &amp; Analyze Payment
            </>
          )}
        </motion.button>
      </section>
    </div>
  );
}
