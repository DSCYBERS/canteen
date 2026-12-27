import { applyCors, getServerEnv, handlePreflight, supabaseRest } from './_lib/supabaseServer.js';
import { checkRateLimit, sendError } from './_lib/errorAndRateLimit.js';

/**
 * GET /api/leaderboard
 * Privacy-safe public Top 10 campus orderers leaderboard from Supabase orders.
 * Excludes cancelled/refunded orders and NEVER exposes phone, email, or enrollment PII.
 */
export default async function handler(req, res) {
  applyCors(req, res, 'GET, OPTIONS', { allowPublicRead: true });
  if (handlePreflight(req, res)) return;
  if (!checkRateLimit(req, res, { bucket: 'leaderboard', maxRequests: 60, windowMs: 60_000 })) return;

  if (req.method !== 'GET') {
    res.status(405).json({ error: 'Method not allowed.' });
    return;
  }

  const env = getServerEnv();
  if (!env.configured) {
    res.status(200).json({ source: 'not_configured', top10: [] });
    return;
  }

  try {
    const rows = await supabaseRest(
      'orders?select=id,total_paise,order_status,department,customers(full_name,customer_type,course)&order=created_at.desc&limit=500'
    );

    const byCustomer = new Map();
    for (const row of Array.isArray(rows) ? rows : []) {
      const status = String(row.order_status || '').toUpperCase();
      if (status === 'CANCELLED' || status === 'REFUNDED') continue;
      const cust = row.customers || {};
      const rawName = String(cust.full_name || 'Campus Guest').trim();
      const key = `${rawName.toLowerCase()}::${String(cust.customer_type || 'STUDENT')}`;
      const existing = byCustomer.get(key) || {
        displayName: rawName,
        customerType: cust.customer_type || 'STUDENT',
        department: cust.course || row.department || 'Campus',
        orderCount: 0,
        totalPaise: 0,
      };
      existing.orderCount += 1;
      existing.totalPaise += Number(row.total_paise || 0);
      byCustomer.set(key, existing);
    }

    const top10 = [...byCustomer.values()]
      .sort((a, b) => (b.orderCount - a.orderCount) || (b.totalPaise - a.totalPaise))
      .slice(0, 10)
      .map((entry, idx) => ({
        rank: idx + 1,
        displayName: entry.displayName,
        customerType: entry.customerType,
        department: entry.department,
        orderCount: entry.orderCount,
        totalInr: Math.round(entry.totalPaise / 100),
      }));

    res.setHeader('Cache-Control', 'public, s-maxage=15, stale-while-revalidate=45');
    res.status(200).json({
      source: 'supabase_live',
      top10,
      updatedAt: new Date().toISOString(),
    });
  } catch (err) {
    sendError(res, 'SERVER_ERROR', {
      statusOverride: 502,
      logContext: { route: 'GET /api/leaderboard', err: err?.message || 'leaderboard_error' },
    });
  }
}
