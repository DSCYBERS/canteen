import assert from 'node:assert/strict';
import {
  EVIDENCE_STATES,
  computePerceptualFingerprint,
  evaluatePaymentEvidence,
  inspectImageBuffer,
  parseUpiOcrText,
} from '../api/_lib/upiEvidenceEngine.js';

// Minimal valid 150x150 PNG header for buffer inspection tests
function makeValidPngBuffer(size = 150) {
  const buf = Buffer.alloc(64, 0x20);
  buf[0] = 0x89; buf[1] = 0x50; buf[2] = 0x4e; buf[3] = 0x47;
  buf[4] = 0x0d; buf[5] = 0x0a; buf[6] = 0x1a; buf[7] = 0x0a;
  buf.writeUInt32BE(size, 16);
  buf.writeUInt32BE(size, 20);
  return buf;
}

const validPng = makeValidPngBuffer(240);
const nowIso = '2026-12-26T08:05:00.000Z';
const orderCreatedIso = '2026-12-26T08:00:00.000Z';

// 1. Valid Google Pay screenshot -> EVIDENCE_SCREENING_PASSED (never PAYMENT_CONFIRMED)
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'Google Pay\nPayment successful\n₹120.00\nPaid to Smart Canteen\nsmartcanteen@okaxis\n26 Dec 2026 01:32 pm\nUPI transaction ID: 635912345678',
    ocrConfidence: 88,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
    configuredMerchantName: 'Smart Canteen',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.EVIDENCE_SCREENING_PASSED);
  assert.notEqual(res.evidenceState, EVIDENCE_STATES.PAYMENT_CONFIRMED);
  assert.equal(res.checks.amountMatches, true);
  assert.equal(res.checks.recipientPassed, true);
  assert.equal(res.checks.timestampPassed, true);
  assert.equal(res.extracted.paymentApp, 'Google Pay');
  assert.equal(res.extracted.effectiveUtr, '635912345678');
}

// 2. Incorrect amount -> AMOUNT_MISMATCH + MANUAL_REVIEW_REQUIRED
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'PhonePe Payment Successful ₹80.00 Paid to smartcanteen@okaxis 26 Dec 2026 01:32 pm UTR: 635912345679',
    ocrConfidence: 90,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('AMOUNT_MISMATCH'));
}

// 3. Old payment evidence (>45m) -> TIMESTAMP_OUTSIDE_CHECKOUT_WINDOW
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: '2026-12-26T06:00:00.000Z',
    submissionTimeIso: nowIso,
    ocrText: 'Paytm Completed ₹120.00 smartcanteen@okaxis 26 Dec 2026 11:30 am Ref No 635912345680',
    ocrConfidence: 85,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('TIMESTAMP_OUTSIDE_CHECKOUT_WINDOW'));
}

// 4. Duplicate SHA-256 & duplicate UTR -> MANUAL_REVIEW_REQUIRED
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'BHIM Payment Successful ₹120.00 smartcanteen@okaxis 26 Dec 2026 01:32 pm 635912345678',
    ocrConfidence: 90,
    imageInfo: inspectImageBuffer(validPng),
    isDuplicateSha256: true,
    isDuplicateUtr: true,
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('DUPLICATE_SCREENSHOT_HASH'));
  assert.ok(res.reasonCodes.includes('DUPLICATE_UTR_REFERENCE'));
}

// 5. Missing timestamp -> TIMESTAMP_MISSING_FROM_SCREENSHOT
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'Google Pay Payment successful ₹120.00 smartcanteen@okaxis 635912345681',
    ocrConfidence: 82,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('TIMESTAMP_MISSING_FROM_SCREENSHOT'));
}

// 6. Unreadable / low OCR confidence -> LOW_OCR_CONFIDENCE
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'blurry',
    ocrConfidence: 12,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('LOW_OCR_CONFIDENCE'));
}

// 7. Incorrect recipient -> RECIPIENT_UNVERIFIED
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'Google Pay Payment successful ₹120.00 someoneelse@okicici 26 Dec 2026 01:32 pm 635912345682',
    ocrConfidence: 90,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('RECIPIENT_UNVERIFIED'));
}

// 8. Pending / failed UPI status -> PAYMENT_NOT_SUCCESSFUL
{
  const res = evaluatePaymentEvidence({
    expectedTotalPaise: 12000,
    orderCreatedAtIso: orderCreatedIso,
    submissionTimeIso: nowIso,
    ocrText: 'PhonePe Payment Pending ₹120.00 smartcanteen@okaxis 26 Dec 2026 01:32 pm 635912345683',
    ocrConfidence: 90,
    imageInfo: inspectImageBuffer(validPng),
    configuredMerchantVpa: 'smartcanteen@okaxis',
  });
  assert.equal(res.evidenceState, EVIDENCE_STATES.MANUAL_REVIEW_REQUIRED);
  assert.ok(res.reasonCodes.includes('PAYMENT_NOT_SUCCESSFUL'));
}

// 9. Corrupt / invalid image buffer -> rejected cleanly
{
  const bad = inspectImageBuffer(Buffer.from('not-an-image'));
  assert.equal(bad.valid, false);
  const fp = computePerceptualFingerprint(validPng);
  assert.equal(fp.length, 16);
  const parsed = parseUpiOcrText('Paytm ₹80.00 Paid to Smart Canteen 123456789012');
  assert.equal(parsed.extractedAmountPaise, 8000);
  assert.equal(parsed.extractedUtr, '123456789012');
}

// 10. Spaced 12-digit UTR and OCR-misread ₹ symbol ('?120.00')
{
  const parsed = parseUpiOcrText('Google Pay Completed ?120.00 UPI transaction ID: 6359 1234 5678', 12000);
  assert.equal(parsed.extractedAmountPaise, 12000);
  assert.equal(parsed.extractedUtr, '635912345678');
  assert.equal(parsed.paymentStatus, 'SUCCESS');
}

console.log('PAYMENT_EVIDENCE_TESTS: 10/10 PASSED');
