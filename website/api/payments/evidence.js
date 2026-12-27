import {
  applyCors,
  getServerEnv,
  handlePreflight,
  parseJsonBody,
  sanitizeText,
  sha256Hex,
  supabaseRest,
} from '../_lib/supabaseServer.js';
import { checkRateLimit, sendError } from '../_lib/errorAndRateLimit.js';
import {
  computePerceptualFingerprint,
  evaluatePaymentEvidence,
  inspectImageBuffer,
} from '../_lib/upiEvidenceEngine.js';

/**
 * POST /api/payments/evidence
 * Gateway-free UPI screenshot upload & automated evidence screening endpoint:
 * - Validates guest order tokenCode + trackingKey (no login required)
 * - Validates PNG/JPEG/WebP magic bytes & <= 5 MB size
 * - Computes SHA-256 & perceptual fingerprint for duplicate detection
 * - Runs server-side evidence evaluation (amount, timestamp, recipient, status, UTR)
 * - Uploads original screenshot to private `payment-evidence` bucket when configured
 * - Records `payment_evidence` row and sets order_status = 'PAYMENT_UNDER_REVIEW'
 * - NEVER marks payment_state = 'CONFIRMED' or merchant_confirmed = true
 */
export default async function handler(req, res) {
  applyCors(req, res, 'POST, OPTIONS');
  res.setHeader('Cache-Control', 'no-store');
  if (handlePreflight(req, res)) return;
  if (!checkRateLimit(req, res, { bucket: 'payment_evidence', maxRequests: 25, windowMs: 60_000 })) return;

  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Method not allowed.' });
    return;
  }

  const body = parseJsonBody(req);
  if (!body || typeof body !== 'object') {
    res.status(400).json({ error: 'Invalid JSON request body.' });
    return;
  }

  const tokenCode = sanitizeText(body.tokenCode || '', 24).toUpperCase();
  const trackingKey = sanitizeText(body.trackingKey || '', 80);
  const utrReference = sanitizeText(body.utrReference || '', 40).toUpperCase();
  const clientOcrText = sanitizeText(body.ocrText || '', 4000);
  const ocrConfidence = Number(body.ocrConfidence || 0);
  const rawBase64 = typeof body.imageBase64 === 'string' ? body.imageBase64.trim() : '';

  if (!rawBase64) {
    res.status(400).json({ error: 'Payment screenshot image is required.' });
    return;
  }

  const cleanBase64 = rawBase64.replace(/^data:image\/[a-zA-Z0-9+.-]+;base64,/, '');
  const imgBuffer = Buffer.from(cleanBase64, 'base64');
  const imageInfo = inspectImageBuffer(imgBuffer);
  if (!imageInfo.valid) {
    res.status(400).json({ error: `Invalid screenshot image (${imageInfo.reason}).` });
    return;
  }

  const imageSha256 = sha256Hex(imgBuffer);
  const perceptualHash = computePerceptualFingerprint(imgBuffer);
  const env = getServerEnv();

  // If Supabase is not yet initialized, still return honest screening analysis without faking DB persistence
  if (!env.configured) {
    const analysis = evaluatePaymentEvidence({
      expectedTotalPaise: Number(body.expectedTotalPaise || 0),
      orderCreatedAtIso: new Date().toISOString(),
      submissionTimeIso: new Date().toISOString(),
      ocrText: clientOcrText,
      ocrConfidence,
      submittedUtr: utrReference,
      imageInfo,
      configuredMerchantVpa: process.env.MERCHANT_UPI_VPA || '',
    });
    res.status(503).json({
      mode: 'not_configured',
      error: 'Database is not initialized yet. Screening preview computed, but live persistence requires Supabase.',
      screening: analysis,
    });
    return;
  }

  if (!/^SC-[A-Z0-9]{4,10}$/.test(tokenCode) || !trackingKey) {
    res.status(400).json({ error: 'Valid tokenCode and trackingKey are required to attach payment evidence.' });
    return;
  }

  try {
    // 1. Verify order exists and trackingKey matches
    const orders = await supabaseRest(
      `orders?select=id,token_code,tracking_token_hash,total_paise,order_status,payment_state,merchant_confirmed,created_at&token_code=eq.${encodeURIComponent(tokenCode)}&limit=1`
    );
    const order = Array.isArray(orders) ? orders[0] : null;
    if (!order || sha256Hex(`${tokenCode}:${trackingKey}`) !== order.tracking_token_hash) {
      res.status(404).json({ error: 'Order not found or tracking key invalid.' });
      return;
    }

    // 2. Duplicate SHA-256 & UTR screening against existing payment_evidence
    const [dupHashes, dupUtrs] = await Promise.all([
      supabaseRest(`payment_evidence?select=id,order_id&image_sha256=eq.${encodeURIComponent(imageSha256)}&limit=1`),
      utrReference
        ? supabaseRest(`payment_evidence?select=id,order_id&submitted_utr=eq.${encodeURIComponent(utrReference)}&limit=1`)
        : Promise.resolve([]),
    ]);

    const isDuplicateSha256 = Array.isArray(dupHashes) && dupHashes.some((r) => r.order_id !== order.id);
    const isDuplicateUtr = Array.isArray(dupUtrs) && dupUtrs.some((r) => r.order_id !== order.id);

    // 3. Evaluate evidence
    const analysis = evaluatePaymentEvidence({
      expectedTotalPaise: Number(order.total_paise),
      orderCreatedAtIso: order.created_at,
      submissionTimeIso: new Date().toISOString(),
      ocrText: clientOcrText,
      ocrConfidence,
      submittedUtr: utrReference,
      imageInfo,
      isDuplicateSha256,
      isDuplicateUtr,
      configuredMerchantVpa: process.env.MERCHANT_UPI_VPA || '',
    });

    // 4. Upload original screenshot to private Supabase Storage bucket `payment-evidence`
    const storagePath = `${tokenCode}/${Date.now()}_${imageSha256.slice(0, 12)}.${imageInfo.format || 'png'}`;
    let storedPrivately = false;
    try {
      const storageUrl = `${env.supabaseUrl}/storage/v1/object/payment-evidence/${storagePath}`;
      const upRes = await fetch(storageUrl, {
        method: 'POST',
        headers: {
          apikey: env.serviceKey,
          Authorization: `Bearer ${env.serviceKey}`,
          'Content-Type': `image/${imageInfo.format || 'png'}`,
          'x-upsert': 'true',
        },
        body: imgBuffer,
      });
      storedPrivately = upRes.ok;
    } catch {
      storedPrivately = false;
    }

    // 5. Insert payment_evidence record (never sets payment_state = CONFIRMED)
    await supabaseRest('payment_evidence', {
      method: 'POST',
      body: {
        order_id: order.id,
        private_storage_path: storedPrivately ? storagePath : `pending_storage/${storagePath}`,
        image_sha256: imageSha256,
        submitted_utr: analysis.extracted.effectiveUtr || null,
        extracted_amount_paise: analysis.extracted.extractedAmountPaise,
        consistency_score: analysis.consistencyScore,
        evidence_state: analysis.evidenceState,
        report_json: {
          perceptualHash,
          checks: analysis.checks,
          extracted: analysis.extracted,
          reasonCodes: analysis.reasonCodes,
          imageDimensions: { width: imageInfo.width, height: imageInfo.height, format: imageInfo.format },
          storedPrivately,
        },
      },
    });

    // 6. Update order status to PAYMENT_UNDER_REVIEW if still pending
    if (order.order_status === 'PAYMENT_PENDING') {
      await supabaseRest(`orders?id=eq.${encodeURIComponent(order.id)}`, {
        method: 'PATCH',
        body: {
          order_status: 'PAYMENT_UNDER_REVIEW',
          updated_at: new Date().toISOString(),
        },
      });
    }

    res.status(200).json({
      ok: true,
      tokenCode,
      evidenceState: analysis.evidenceState,
      consistencyScore: analysis.consistencyScore,
      checks: analysis.checks,
      extracted: analysis.extracted,
      reasonCodes: analysis.reasonCodes,
      merchantConfirmed: false,
      message: analysis.note,
    });
  } catch (err) {
    sendError(res, 'SERVER_ERROR', {
      statusOverride: 502,
      logContext: { route: 'POST /api/payments/evidence', err: err?.message || 'evidence_error' },
    });
  }
}
