import crypto from 'node:crypto';
import {
  applyCors,
  getServerEnv,
  handlePreflight,
  parseJsonBody,
  sanitizeText,
  supabaseRest,
} from './_lib/supabaseServer.js';
import { checkRateLimit, sendError } from './_lib/errorAndRateLimit.js';

const ANDROID_TO_DB_STATUS = {
  SUBMITTED: 'PAYMENT_PENDING',
  ACCEPTED: 'CONFIRMED',
  PREPARING: 'PREPARING',
  PARTIALLY_PREPARED: 'PARTIALLY_PREPARED',
  READY: 'READY',
  COLLECTED: 'COLLECTED',
  DELAYED: 'DELAYED',
  REJECTED: 'CANCELLED',
  RESCHEDULE_REQUIRED: 'RESCHEDULE_REQUIRED',
  PAYMENT_PENDING: 'PAYMENT_PENDING',
  PAYMENT_UNDER_REVIEW: 'PAYMENT_UNDER_REVIEW',
  PAYMENT_VERIFIED: 'PAYMENT_VERIFIED',
  CONFIRMED: 'CONFIRMED',
  SCHEDULED: 'SCHEDULED',
  CANCELLED: 'CANCELLED',
  REFUND_PENDING: 'REFUND_PENDING',
  REFUNDED: 'REFUNDED',
};

const VALID_PAYMENT_STATES = new Set(['SUSPICIOUS', 'UNVERIFIED', 'CONFIRMED']);

function safeEq(a, b) {
  const bufA = Buffer.from(String(a || ''), 'utf8');
  const bufB = Buffer.from(String(b || ''), 'utf8');
  if (bufA.length === 0 || bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

function getExpectedStaffSyncKey() {
  return (process.env.STAFF_SYNC_KEY || process.env.ADMIN_JWT_SECRET || '').trim();
}

function isStaffAuthorized(req) {
  const expected = getExpectedStaffSyncKey();
  if (!expected) return { ok: false, reason: 'not_configured' };

  const headerKey = typeof req.headers?.['x-staff-sync-key'] === 'string'
    ? req.headers['x-staff-sync-key'].trim()
    : '';
  const authHeader = typeof req.headers?.authorization === 'string'
    ? req.headers.authorization.trim()
    : '';
  const bearerKey = authHeader.toLowerCase().startsWith('bearer ')
    ? authHeader.slice(7).trim()
    : '';

  const provided = headerKey || bearerKey;
  if (!provided || !safeEq(provided, expected)) {
    return { ok: false, reason: 'unauthorized' };
  }
  return { ok: true };
}

/**
 * /api/orders
 * Authenticated staff endpoint for the Android Admin APK:
 * - GET  /api/orders : Fetch recent orders placed on the website + POS
 * - PATCH /api/orders : Update order status or Layer-7 payment confirmation from the Android app
 */
export default async function handler(req, res) {
  applyCors(req, res, 'GET, PATCH, POST, OPTIONS');
  res.setHeader('Cache-Control', 'no-store');
  if (handlePreflight(req, res)) return;
  if (!checkRateLimit(req, res, { bucket: 'staff_orders', maxRequests: 120, windowMs: 60_000 })) return;

  if (req.method === 'POST') {
    res.status(400).json({
      error: 'Use POST /api/orders/checkout for guest order submission.',
    });
    return;
  }

  if (req.method !== 'GET' && req.method !== 'PATCH') {
    res.status(405).json({ error: 'Method not allowed.' });
    return;
  }

  const env = getServerEnv();
  if (!env.configured) {
    res.status(503).json({
      mode: 'not_configured',
      error: 'Supabase backend is not configured yet on Vercel.',
    });
    return;
  }

  const auth = isStaffAuthorized(req);
  if (!auth.ok) {
    if (auth.reason === 'not_configured') {
      res.status(503).json({
        mode: 'not_configured',
        error: 'STAFF_SYNC_KEY (or ADMIN_JWT_SECRET) is not configured on Vercel.',
      });
      return;
    }
    res.status(401).json({
      error: 'Authentication required. Guests should use GET /api/orders/track?token=...&pin=....',
    });
    return;
  }

  if (req.method === 'GET') {
    try {
      const limitParam = Math.min(Math.max(Number(req.query?.limit) || 100, 1), 200);
      const rows = await supabaseRest(
        `orders?select=id,token_code,department,order_status,payment_state,merchant_confirmed,subtotal_paise,total_paise,prepared_item_count,created_at,updated_at,customers(full_name,customer_type,mobile_number,email,enrollment_no,course,semester),pickup_slots(id,slot_code,label,window_text),order_items(dish_name_snapshot,variant_label_snapshot,customizations_snapshot,unit_price_paise_snapshot,quantity),payment_evidence(submitted_utr,extracted_amount_paise,evidence_state,consistency_score,private_storage_path,report_json)&order=created_at.desc&limit=${limitParam}`
      );

      const orders = (Array.isArray(rows) ? rows : []).map((row) => {
        const cust = row.customers || {};
        const slot = row.pickup_slots || {};
        const items = Array.isArray(row.order_items) ? row.order_items : [];
        const evidenceList = Array.isArray(row.payment_evidence) ? row.payment_evidence : [];
        const latestEvidence = evidenceList[0] || {};
        const itemCount = items.reduce((acc, it) => acc + Number(it.quantity || 0), 0) || 1;
        const itemsSummary = items
          .map((it) => {
            const variant = it.variant_label_snapshot && it.variant_label_snapshot !== 'Regular'
              ? ` (${it.variant_label_snapshot})`
              : '';
            const custom = it.customizations_snapshot ? ` [${it.customizations_snapshot}]` : '';
            return `${it.quantity}x ${it.dish_name_snapshot}${variant}${custom}`;
          })
          .join(', ');

        return {
          id: row.id,
          tokenCode: row.token_code,
          customerName: cust.full_name || 'Website Guest',
          customerType: cust.customer_type || 'STUDENT',
          mobileNumber: cust.mobile_number || '',
          email: cust.email || '',
          enrollmentNo: cust.enrollment_no || '',
          course: cust.course || '',
          semester: cust.semester || '',
          department: row.department || 'General',
          slotId: slot.slot_code || slot.id || '',
          slotLabel: slot.label ? `${slot.label} (${slot.window_text || ''})`.trim() : '',
          itemsSummary: itemsSummary || 'Canteen Order',
          itemCount,
          totalPaise: Number(row.total_paise || 0),
          totalInr: Math.round(Number(row.total_paise || 0) / 100),
          orderStatus: row.order_status,
          paymentState: row.payment_state,
          merchantConfirmed: Boolean(row.merchant_confirmed),
          utrReference: latestEvidence.submitted_utr || '',
          extractedAmountPaise: latestEvidence.extracted_amount_paise ?? null,
          evidenceState: latestEvidence.evidence_state || 'NOT_SUBMITTED',
          consistencyScore: Number(latestEvidence.consistency_score || 0),
          evidenceReport: latestEvidence.report_json || null,
          createdAt: row.created_at,
          updatedAt: row.updated_at,
        };
      });

      res.status(200).json({
        ok: true,
        orders,
        syncedAt: new Date().toISOString(),
      });
    } catch (err) {
      sendError(res, 'SERVER_ERROR', {
        statusOverride: 502,
        logContext: { route: 'GET /api/orders', err: err?.message || 'orders_fetch_error' },
      });
    }
    return;
  }

  // PATCH /api/orders — update status or merchant payment confirmation from Android app
  const body = parseJsonBody(req);
  if (!body || typeof body !== 'object') {
    res.status(400).json({ error: 'Invalid JSON request body.' });
    return;
  }

  const orderId = sanitizeText(body.orderId || '', 80);
  const tokenCode = sanitizeText(body.tokenCode || '', 24).toUpperCase();
  if (!orderId && !tokenCode) {
    res.status(400).json({ error: 'Provide orderId or tokenCode.' });
    return;
  }

  const patch = { updated_at: new Date().toISOString() };
  if (body.orderStatus) {
    const mappedStatus = ANDROID_TO_DB_STATUS[String(body.orderStatus).trim().toUpperCase()];
    if (!mappedStatus) {
      res.status(400).json({ error: `Unsupported orderStatus: ${body.orderStatus}` });
      return;
    }
    patch.order_status = mappedStatus;
    if (mappedStatus === 'COLLECTED') {
      patch.collected_at = new Date().toISOString();
    }
  }

  if (body.paymentState) {
    const pState = String(body.paymentState).trim().toUpperCase();
    if (!VALID_PAYMENT_STATES.has(pState)) {
      res.status(400).json({ error: `Unsupported paymentState: ${body.paymentState}` });
      return;
    }
    patch.payment_state = pState;
  }

  if (typeof body.merchantConfirmed === 'boolean') {
    patch.merchant_confirmed = body.merchantConfirmed;
  }

  try {
    const filter = tokenCode
      ? `token_code=eq.${encodeURIComponent(tokenCode)}`
      : `id=eq.${encodeURIComponent(orderId)}`;

    const updatedRows = await supabaseRest(`orders?${filter}`, {
      method: 'PATCH',
      headers: { Prefer: 'return=representation' },
      body: patch,
    });
    const updated = Array.isArray(updatedRows) ? updatedRows[0] : updatedRows;
    if (!updated) {
      res.status(404).json({ error: 'Order not found.' });
      return;
    }

    await supabaseRest('audit_logs', {
      method: 'POST',
      body: {
        actor_label: sanitizeText(body.actor || 'android_staff_app', 60),
        entity_type: 'ORDER',
        entity_id: String(updated.id),
        action: 'ORDER_SYNC_UPDATE',
        summary: `Android app updated ${updated.token_code}: status=${updated.order_status}, payment=${updated.payment_state}, confirmed=${updated.merchant_confirmed}`,
      },
    }).catch(() => {});

    res.status(200).json({
      ok: true,
      order: {
        id: updated.id,
        tokenCode: updated.token_code,
        orderStatus: updated.order_status,
        paymentState: updated.payment_state,
        merchantConfirmed: Boolean(updated.merchant_confirmed),
        updatedAt: updated.updated_at,
      },
    });
  } catch (err) {
    sendError(res, 'SERVER_ERROR', {
      statusOverride: 502,
      logContext: { route: 'PATCH /api/orders', err: err?.message || 'orders_patch_error' },
    });
  }
}
