import crypto from 'node:crypto';
import { applyCors, getServerEnv, handlePreflight, parseJsonBody, sanitizeText, supabaseRest } from './_lib/supabaseServer.js';
import { checkRateLimit, sendError } from './_lib/errorAndRateLimit.js';

function isStaffAuthorized(req) {
  const expected = (process.env.STAFF_SYNC_KEY || process.env.ADMIN_JWT_SECRET || '').trim();
  if (!expected) return false;
  const headerKey = typeof req.headers?.['x-staff-sync-key'] === 'string'
    ? req.headers['x-staff-sync-key'].trim()
    : '';
  if (!headerKey) return false;
  const a = Buffer.from(headerKey, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

/**
 * GET /api/menu — Public read-only live menu and pickup slot catalog.
 * PATCH /api/menu — Authenticated staff menu availability/price or slot status update from Android APK.
 */
export default async function handler(req, res) {
  const isWrite = req.method === 'PATCH' || req.method === 'POST' || req.method === 'DELETE';
  applyCors(req, res, 'GET, POST, PATCH, DELETE, OPTIONS', { allowPublicRead: !isWrite });
  if (handlePreflight(req, res)) return;
  if (!checkRateLimit(req, res, { bucket: 'menu', maxRequests: 120, windowMs: 60_000 })) return;

  if (!['GET', 'POST', 'PATCH', 'DELETE'].includes(req.method)) {
    res.status(405).json({ error: 'Method not allowed.' });
    return;
  }

  const env = getServerEnv();
  if (!env.configured) {
    res.status(503).json({
      mode: 'not_configured',
      error: 'Supabase backend is not configured yet. Configure SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY on Vercel.',
    });
    return;
  }

  if (isWrite) {
    if (!isStaffAuthorized(req)) {
      res.status(401).json({ error: 'Staff authorization required for menu/slot updates.' });
      return;
    }

    if (req.method === 'DELETE') {
      const dishId = sanitizeText(req.query?.dishId || req.query?.sku || '', 80);
      if (!dishId) {
        res.status(400).json({ error: 'Provide dishId or sku to delete.' });
        return;
      }
      try {
        await supabaseRest(`menu_items?sku=eq.${encodeURIComponent(dishId)}`, { method: 'DELETE' });
        res.status(200).json({ ok: true, deleted: 'menu_item', dishId });
      } catch (err) {
        sendError(res, 'SERVER_ERROR', {
          statusOverride: 502,
          logContext: { route: 'DELETE /api/menu', err: err?.message || 'menu_delete_error' },
        });
      }
      return;
    }

    const body = parseJsonBody(req);
    if (!body || typeof body !== 'object') {
      res.status(400).json({ error: 'Invalid JSON request body.' });
      return;
    }
    try {
      if (body.slotId && body.slotStatus) {
        const slotId = sanitizeText(body.slotId, 80);
        const slotStatus = sanitizeText(body.slotStatus, 32).toUpperCase();
        await supabaseRest(`pickup_slots?slot_code=eq.${encodeURIComponent(slotId)}`, {
          method: 'PATCH',
          body: { slot_status: slotStatus, updated_at: new Date().toISOString() },
        });
        res.status(200).json({ ok: true, updated: 'slot', slotId, slotStatus });
        return;
      }

      const dishId = sanitizeText(body.dishId || body.sku || '', 80);
      if (!dishId) {
        res.status(400).json({ error: 'Provide dishId/sku or slotId.' });
        return;
      }

      let categoryId = undefined;
      if (typeof body.category === 'string' && body.category.trim()) {
        const catName = sanitizeText(body.category, 60);
        const existingCats = await supabaseRest(
          `menu_categories?select=id,name&name=eq.${encodeURIComponent(catName)}&limit=1`
        );
        if (Array.isArray(existingCats) && existingCats[0]?.id) {
          categoryId = existingCats[0].id;
        } else {
          const createdCat = await supabaseRest('menu_categories', {
            method: 'POST',
            headers: { Prefer: 'return=representation' },
            body: { name: catName, display_order: 99, active: true },
          });
          if (Array.isArray(createdCat) && createdCat[0]?.id) {
            categoryId = createdCat[0].id;
          }
        }
      }

      const patch = { updated_at: new Date().toISOString() };
      if (typeof body.name === 'string' && body.name.trim()) patch.name = sanitizeText(body.name, 80);
      if (typeof body.description === 'string') patch.description = sanitizeText(body.description, 240);
      if (typeof body.available === 'boolean') patch.available = body.available;
      if (typeof body.jainAvailable === 'boolean') patch.jain_available = body.jainAvailable;
      if (typeof body.bestseller === 'boolean') patch.bestseller = body.bestseller;
      if (Number.isInteger(body.pricePaise) && body.pricePaise > 0) patch.price_paise = body.pricePaise;
      if (Number.isInteger(body.prepMinutes) && body.prepMinutes > 0) patch.prep_minutes = body.prepMinutes;
      if (categoryId) patch.category_id = categoryId;

      if (req.method === 'POST') {
        const insertBody = {
          sku: dishId,
          name: patch.name || dishId,
          description: patch.description || 'Fresh campus special.',
          price_paise: patch.price_paise || 6000,
          prep_minutes: patch.prep_minutes || 8,
          jain_available: patch.jain_available ?? true,
          bestseller: patch.bestseller ?? false,
          available: patch.available ?? true,
          display_order: 999,
          ...(categoryId ? { category_id: categoryId } : {}),
        };
        await supabaseRest('menu_items?on_conflict=sku', {
          method: 'POST',
          headers: { Prefer: 'resolution=merge-duplicates,return=representation' },
          body: insertBody,
        });
        res.status(200).json({ ok: true, upserted: 'menu_item', dishId });
        return;
      }

      const updatedRows = await supabaseRest(`menu_items?sku=eq.${encodeURIComponent(dishId)}`, {
        method: 'PATCH',
        headers: { Prefer: 'return=representation' },
        body: patch,
      });
      if (Array.isArray(updatedRows) && updatedRows.length === 0 && patch.name && patch.price_paise) {
        await supabaseRest('menu_items?on_conflict=sku', {
          method: 'POST',
          headers: { Prefer: 'resolution=merge-duplicates' },
          body: {
            sku: dishId,
            name: patch.name,
            description: patch.description || 'Fresh campus special.',
            price_paise: patch.price_paise,
            prep_minutes: patch.prep_minutes || 8,
            jain_available: patch.jain_available ?? true,
            bestseller: patch.bestseller ?? false,
            available: patch.available ?? true,
            display_order: 999,
            ...(categoryId ? { category_id: categoryId } : {}),
          },
        });
      }
      res.status(200).json({ ok: true, updated: 'menu_item', dishId });
      return;
    } catch (err) {
      sendError(res, 'SERVER_ERROR', {
        statusOverride: 502,
        logContext: { route: `${req.method} /api/menu`, err: err?.message || 'menu_write_error' },
      });
      return;
    }
  }

  try {
    const [categories, items, slots] = await Promise.all([
      supabaseRest('menu_categories?select=id,name,display_order,active&active=eq.true&order=display_order.asc'),
      supabaseRest(
        'menu_items?select=id,sku,name,description,price_paise,prep_minutes,jain_available,bestseller,available,display_order,image_storage_path,menu_categories(name),menu_variants(id,label,price_delta_paise,available)&order=display_order.asc'
      ),
      supabaseRest(
        'pickup_slots?select=id,slot_code,department,label,window_text,slot_status,sort_order,is_advance_enabled,max_orders_per_slot,current_booked_count,auto_close_when_full&order=sort_order.asc'
      ),
    ]);

    const normalizedSlots = (Array.isArray(slots) ? slots : []).map((s) => {
      const cap = s.max_orders_per_slot != null ? Number(s.max_orders_per_slot) : null;
      const booked = Number(s.current_booked_count ?? 0);
      const remaining = cap && cap > 0 ? Math.max(cap - booked, 0) : null;
      const isFullyBooked = s.slot_status !== 'OPEN' || (cap !== null && cap > 0 && booked >= cap);
      return { ...s, remaining_slots: remaining, is_fully_booked: isFullyBooked };
    });

    res.setHeader('Cache-Control', 'public, s-maxage=2, stale-while-revalidate=10');
    res.status(200).json({
      source: 'supabase_live',
      categories: Array.isArray(categories) ? categories : [],
      items: Array.isArray(items) ? items : [],
      slots: normalizedSlots,
      fetchedAt: new Date().toISOString(),
    });
  } catch (err) {
    sendError(res, 'SERVER_ERROR', {
      statusOverride: 502,
      logContext: { route: '/api/menu', err: err?.message || 'db_error' },
    });
  }
}
