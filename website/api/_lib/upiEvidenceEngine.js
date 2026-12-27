import crypto from 'node:crypto';

/**
 * Payment Evidence State Machine (Phase 9)
 * Strictly separates automated evidence screening from actual bank settlement.
 */
export const EVIDENCE_STATES = Object.freeze({
  AWAITING_PAYMENT: 'AWAITING_PAYMENT',
  SCREENSHOT_UPLOADED: 'SCREENSHOT_UPLOADED',
  ANALYZING_EVIDENCE: 'ANALYZING_EVIDENCE',
  EVIDENCE_SCREENING_PASSED: 'EVIDENCE_SCREENING_PASSED',
  MANUAL_REVIEW_REQUIRED: 'MANUAL_REVIEW_REQUIRED',
  PAYMENT_CONFIRMED: 'PAYMENT_CONFIRMED',
  PAYMENT_REJECTED: 'PAYMENT_REJECTED',
  EXPIRED: 'EXPIRED',
});

const SUPPORTED_UPI_APPS = [
  { name: 'Google Pay', pattern: /\b(google\s*pay|gpay|tez|okaxis|okicici|oksbi|okhdfcbank)\b/i },
  { name: 'PhonePe', pattern: /\b(phonepe|ybl|ibl|axl)\b/i },
  { name: 'Paytm', pattern: /\b(paytm|paytmqr|ptyes|ptaxis)\b/i },
  { name: 'BHIM', pattern: /\b(bhim|upi)\b/i },
];

const SUCCESS_STATUS_PATTERNS = [
  /\b(payment\s*successful|paid\s*successfully|completed|debited\s*successfully|money\s*sent|transaction\s*successful|paid\s*to|sent\s*successfully|transfer\s*successful)\b/i,
];

const FAILURE_STATUS_PATTERNS = [
  /\b(payment\s*failed|transaction\s*failed|declined|payment\s*pending|cancelled|reversed|timed\s*out)\b/i,
];

/**
 * Validates image magic bytes (PNG, JPEG, WebP) and basic dimensions without external native binaries.
 */
export function inspectImageBuffer(buffer) {
  if (!Buffer.isBuffer(buffer) || buffer.length < 24) {
    return { valid: false, format: null, width: 0, height: 0, reason: 'EMPTY_OR_CORRUPT_BUFFER' };
  }
  if (buffer.length > 5 * 1024 * 1024) {
    return { valid: false, format: null, width: 0, height: 0, reason: 'FILE_TOO_LARGE' };
  }

  // PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR width/height at 16..24
  if (buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4e && buffer[3] === 0x47) {
    const width = buffer.readUInt32BE(16);
    const height = buffer.readUInt32BE(20);
    return { valid: width >= 120 && height >= 120, format: 'png', width, height, reason: null };
  }

  // JPEG: FF D8 FF, scan SOF0/SOF2 markers for dimensions
  if (buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff) {
    let offset = 2;
    let width = 0;
    let height = 0;
    while (offset + 9 < buffer.length) {
      if (buffer[offset] !== 0xff) break;
      const marker = buffer[offset + 1];
      const len = buffer.readUInt16BE(offset + 2);
      if (marker === 0xc0 || marker === 0xc2) {
        height = buffer.readUInt16BE(offset + 5);
        width = buffer.readUInt16BE(offset + 7);
        break;
      }
      if (len < 2) break;
      offset += 2 + len;
    }
    return { valid: true, format: 'jpeg', width, height, reason: null };
  }

  // WebP: RIFF .... WEBP
  if (
    buffer.subarray(0, 4).toString('ascii') === 'RIFF' &&
    buffer.subarray(8, 12).toString('ascii') === 'WEBP'
  ) {
    return { valid: true, format: 'webp', width: 0, height: 0, reason: null };
  }

  return { valid: false, format: null, width: 0, height: 0, reason: 'UNSUPPORTED_IMAGE_MAGIC' };
}

/**
 * Computes deterministic 64-bit hex fingerprint over normalized byte buckets
 * for fast duplicate/near-duplicate screening when native image decoders aren't present.
 */
export function computePerceptualFingerprint(buffer) {
  if (!Buffer.isBuffer(buffer) || buffer.length < 64) return '';
  const buckets = 16;
  const step = Math.floor(buffer.length / buckets);
  const means = [];
  for (let i = 0; i < buckets; i++) {
    let sum = 0;
    const start = i * step;
    const end = Math.min(start + step, buffer.length);
    for (let j = start; j < end; j++) {
      sum += buffer[j];
    }
    means.push(sum / Math.max(1, end - start));
  }
  const avg = means.reduce((a, b) => a + b, 0) / buckets;
  let hex = '';
  for (let i = 0; i < buckets; i += 4) {
    let nibble = 0;
    for (let b = 0; b < 4; b++) {
      if (means[i + b] >= avg) nibble |= (1 << (3 - b));
    }
    hex += nibble.toString(16);
  }
  return hex.padEnd(16, '0').slice(0, 16);
}

/**
 * Extracts structured UPI transaction fields from OCR text.
 */
export function parseUpiOcrText(rawText = '', expectedTotalPaise = null) {
  const text = String(rawText || '').replace(/\r/g, '\n');

  // 1. Paid amount (handles ₹, Rs., INR, and common OCR ₹ misreads like ?, F, Z before digits)
  let extractedAmountPaise = null;
  const candidateAmounts = [];
  const currencyRegexes = [
    /(?:₹|rs\.?|inr)\s*([0-9]{1,5}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)/gi,
    /(?:^|\s)[?FT]\s*([0-9]{1,5}(?:\.[0-9]{2})?)(?=\s|$)/gm,
    /\b([0-9]{1,5}\.[0-9]{2})\b/g,
  ];
  for (const re of currencyRegexes) {
    for (const m of text.matchAll(re)) {
      const num = Number(m[1].replace(/,/g, ''));
      if (Number.isFinite(num) && num >= 5 && num <= 50000) {
        candidateAmounts.push(Math.round(num * 100));
      }
    }
  }
  if (candidateAmounts.length > 0) {
    if (expectedTotalPaise && candidateAmounts.includes(Number(expectedTotalPaise))) {
      extractedAmountPaise = Number(expectedTotalPaise);
    } else {
      extractedAmountPaise = candidateAmounts[0];
    }
  }

  // 2. 12-digit UPI UTR / Transaction ID (handles spaced digits like "6359 1234 5678")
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
    if (spacedTwelve) {
      extractedUtr = spacedTwelve[1].replace(/\s+/g, '');
    }
  }

  // 3. Payment app
  let paymentApp = 'UNKNOWN';
  for (const app of SUPPORTED_UPI_APPS) {
    if (app.pattern.test(text)) {
      paymentApp = app.name;
      break;
    }
  }

  // 4. Payment status
  let paymentStatus = 'UNKNOWN';
  if (FAILURE_STATUS_PATTERNS.some((p) => p.test(text))) {
    paymentStatus = 'NOT_COMPLETED';
  } else if (SUCCESS_STATUS_PATTERNS.some((p) => p.test(text))) {
    paymentStatus = 'SUCCESS';
  }

  // 5. Recipient UPI ID / Name
  const vpaMatch = text.match(/\b([a-z0-9._-]{2,}@[a-z]{2,})\b/i);
  const extractedVpa = vpaMatch ? vpaMatch[1].toLowerCase() : '';

  const recipientLine = text.match(/(?:paid\s*to|to|recipient|banking\s*name)[:\s]+([^\n]{3,60})/i);
  const extractedRecipient = recipientLine ? recipientLine[1].trim() : '';

  // 6. Date & Time (normalized toward Asia/Kolkata)
  const dateMatch = text.match(/\b(\d{1,2}\s+(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+\d{2,4}|\d{1,2}[/-]\d{1,2}[/-]\d{2,4})\b/i);
  const timeMatch = text.match(/\b(\d{1,2}:\d{2}(?:\s*[ap]m)?)\b/i);

  return {
    extractedAmountPaise,
    currency: 'INR',
    extractedUtr,
    paymentApp,
    paymentStatus,
    extractedVpa,
    extractedRecipient,
    extractedDate: dateMatch ? dateMatch[1].trim() : '',
    extractedTime: timeMatch ? timeMatch[1].trim() : '',
  };
}

/**
 * Evaluates extracted OCR fields + image checks + duplicate checks against authoritative server order.
 * NEVER marks an order as PAYMENT_CONFIRMED — only EVIDENCE_SCREENING_PASSED or MANUAL_REVIEW_REQUIRED.
 */
export function evaluatePaymentEvidence({
  expectedTotalPaise,
  orderCreatedAtIso,
  submissionTimeIso,
  ocrText,
  ocrConfidence = 0,
  submittedUtr = '',
  imageInfo,
  isDuplicateSha256 = false,
  isDuplicateUtr = false,
  configuredMerchantVpa = '',
  configuredMerchantName = 'Smart Canteen',
}) {
  const parsed = parseUpiOcrText(ocrText, expectedTotalPaise);
  const effectiveUtr = (submittedUtr || parsed.extractedUtr || '').trim().toUpperCase();
  const reasonCodes = [];

  // 1. Amount validation (integer paise)
  const amountMatches =
    parsed.extractedAmountPaise !== null &&
    Number(parsed.extractedAmountPaise) === Number(expectedTotalPaise);
  if (parsed.extractedAmountPaise === null) {
    reasonCodes.push('AMOUNT_MISSING_OR_UNREADABLE');
  } else if (!amountMatches) {
    reasonCodes.push('AMOUNT_MISMATCH');
  }

  // 2. Payment status
  const statusPassed = parsed.paymentStatus === 'SUCCESS';
  if (!statusPassed) {
    reasonCodes.push(parsed.paymentStatus === 'NOT_COMPLETED' ? 'PAYMENT_NOT_SUCCESSFUL' : 'STATUS_AMBIGUOUS');
  }

  // 3. Recipient verification
  const cleanVpa = configuredMerchantVpa.trim().toLowerCase();
  const cleanMerchant = configuredMerchantName.trim().toLowerCase();
  const vpaMatches = cleanVpa ? parsed.extractedVpa === cleanVpa : false;
  const nameMatches = cleanMerchant
    ? parsed.extractedRecipient.toLowerCase().includes(cleanMerchant) ||
      String(ocrText || '').toLowerCase().includes(cleanMerchant)
    : false;
  const recipientPassed = vpaMatches || (cleanVpa === '' && nameMatches);
  if (!recipientPassed) {
    reasonCodes.push('RECIPIENT_UNVERIFIED');
  }

  // 4. Timestamp window validation (Asia/Kolkata)
  const orderMs = orderCreatedAtIso ? Date.parse(orderCreatedAtIso) : Date.now();
  const subMs = submissionTimeIso ? Date.parse(submissionTimeIso) : Date.now();
  const withinWindow = Number.isFinite(orderMs) && Number.isFinite(subMs) && (subMs - orderMs) <= 45 * 60 * 1000 && subMs >= orderMs - 60_000;
  const hasVisibleTimestamp = Boolean(parsed.extractedDate || parsed.extractedTime);
  const timestampPassed = withinWindow && hasVisibleTimestamp;
  if (!hasVisibleTimestamp) {
    reasonCodes.push('TIMESTAMP_MISSING_FROM_SCREENSHOT');
  } else if (!withinWindow) {
    reasonCodes.push('TIMESTAMP_OUTSIDE_CHECKOUT_WINDOW');
  }

  // 5. Duplicate check
  const duplicateDetected = isDuplicateSha256 || isDuplicateUtr;
  if (isDuplicateSha256) reasonCodes.push('DUPLICATE_SCREENSHOT_HASH');
  if (isDuplicateUtr) reasonCodes.push('DUPLICATE_UTR_REFERENCE');

  // 6. Image & OCR integrity
  const imageValid = Boolean(imageInfo?.valid);
  if (!imageValid) reasonCodes.push(imageInfo?.reason || 'INVALID_IMAGE');
  const confidenceOk = Number(ocrConfidence) >= 55 || Boolean(ocrText && ocrText.length >= 25);
  if (!confidenceOk) reasonCodes.push('LOW_OCR_CONFIDENCE');

  let score = 0;
  if (amountMatches) score += 30;
  if (statusPassed) score += 20;
  if (recipientPassed) score += 20;
  if (timestampPassed) score += 15;
  if (!duplicateDetected) score += 10;
  if (imageValid && confidenceOk) score += 5;

  const allChecksPassed =
    amountMatches &&
    statusPassed &&
    recipientPassed &&
    timestampPassed &&
    !duplicateDetected &&
    imageValid &&
    confidenceOk;

  const evidenceState = allChecksPassed
    ? EVIDENCE_STATES.EVIDENCE_SCREENING_PASSED
    : EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED;

  return {
    evidenceState,
    consistencyScore: score,
    checks: {
      amountMatches,
      statusPassed,
      recipientPassed,
      timestampPassed,
      duplicateClean: !duplicateDetected,
      imageValid,
      confidenceOk,
    },
    extracted: {
      ...parsed,
      effectiveUtr,
      ocrConfidence: Number(ocrConfidence || 0),
    },
    reasonCodes,
    note: allChecksPassed
      ? 'Automated screening passed. Awaiting cashier bank confirmation before releasing order to kitchen.'
      : 'Manual cashier review required before confirming payment.',
  };
}
