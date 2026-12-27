import { ASSET_REGISTRY_MAP } from '../data/assetRegistryMap';
import { REFERENCE_MENU, REFERENCE_SLOTS } from '../data/referenceMenu';
import { API_BASE_URL, isBackendApiConfigured, isSupabaseConfigured, supabase } from '../lib/supabase';
import { foodImageForDish, type CartEntry, type GuestIdentity, type MenuItem, type PickupSlot, type TrackedOrder } from '../types/canteen';

export interface LiveMenuResponse {
  items: MenuItem[];
  source: 'supabase_live' | 'preview_catalog';
}

export interface LiveSlotsResponse {
  slots: PickupSlot[];
  source: 'supabase_live' | 'preview_catalog';
}

async function fetchFromMenuApi(): Promise<{ items: MenuItem[]; slots: PickupSlot[] } | null> {
  try {
    const base = API_BASE_URL || '';
    const res = await fetch(`${base}/api/menu`, {
      headers: { Accept: 'application/json' },
      cache: 'no-store',
    });
    if (!res.ok) return null;
    const json = (await res.json()) as {
      items?: Array<Record<string, unknown>>;
      slots?: Array<Record<string, unknown>>;
    };
    const items: MenuItem[] = (json.items ?? []).map((row) => {
      const catObj = row.menu_categories as { name?: string } | null;
      const vars = Array.isArray(row.menu_variants)
        ? row.menu_variants.map((v: { label: string; price_delta_paise: number }) => ({
            label: v.label,
            priceDeltaInr: Math.round(v.price_delta_paise / 100),
          }))
        : [];
      const catName = catObj?.name ?? 'Snacks';
      const dishName = String(row.name ?? '');
      const dishId = String(row.sku || row.id || '');
      const regAsset = ASSET_REGISTRY_MAP[dishId];
      return {
        id: dishId,
        name: dishName,
        category: catName,
        description: String(row.description ?? ''),
        priceInr: Math.round(Number(row.price_paise ?? 0) / 100),
        prepMinutes: Number(row.prep_minutes ?? 10),
        jainAvailable: Boolean(row.jain_available),
        bestseller: Boolean(row.bestseller),
        available: Boolean(row.available),
        imageUrl: regAsset?.heroUrl ?? foodImageForDish(dishName, catName),
        thumbnailUrl: regAsset?.thumbnailUrl,
        manifestUrl: regAsset?.manifestUrl,
        variants: vars,
      };
    });
    const slots: PickupSlot[] = (json.slots ?? []).map((row) => {
      const cap = row.max_orders_per_slot != null ? Number(row.max_orders_per_slot) : null;
      const booked = Number(row.current_booked_count ?? 0);
      const remaining = cap && cap > 0 ? Math.max(cap - booked, 0) : null;
      const status = row.slot_status as PickupSlot['slotStatus'];
      return {
        id: String(row.slot_code || row.id || ''),
        department: String(row.department ?? ''),
        label: String(row.label ?? ''),
        windowText: String(row.window_text ?? ''),
        slotStatus: status,
        sortOrder: Number(row.sort_order ?? 0),
        maxOrdersPerSlot: cap,
        currentBookedCount: booked,
        remainingSlots: remaining,
        isFullyBooked: status !== 'OPEN' || (cap !== null && cap > 0 && booked >= cap),
      };
    });
    return { items, slots };
  } catch {
    return null;
  }
}

export async function fetchMenuItems(): Promise<LiveMenuResponse> {
  if (supabase && isSupabaseConfigured) {
    const { data, error } = await supabase
      .from('menu_items')
      .select('id, sku, name, description, price_paise, prep_minutes, jain_available, bestseller, available, menu_categories(name), menu_variants(label, price_delta_paise)')
      .order('display_order', { ascending: true });

    if (!error && data && data.length > 0) {
      const items: MenuItem[] = data.map((row: Record<string, unknown>) => {
        const catObj = row.menu_categories as { name?: string } | null;
        const vars = Array.isArray(row.menu_variants)
          ? row.menu_variants.map((v: { label: string; price_delta_paise: number }) => ({
              label: v.label,
              priceDeltaInr: Math.round(v.price_delta_paise / 100),
            }))
          : [];
        const catName = catObj?.name ?? 'Snacks';
        const dishName = String(row.name);
        const dishId = String(row.sku || row.id);
        const regAsset = ASSET_REGISTRY_MAP[dishId];
        return {
          id: dishId,
          name: dishName,
          category: catName,
          description: String(row.description ?? ''),
          priceInr: Math.round(Number(row.price_paise) / 100),
          prepMinutes: Number(row.prep_minutes ?? 10),
          jainAvailable: Boolean(row.jain_available),
          bestseller: Boolean(row.bestseller),
          available: Boolean(row.available),
          imageUrl: regAsset?.heroUrl ?? foodImageForDish(dishName, catName),
          thumbnailUrl: regAsset?.thumbnailUrl,
          manifestUrl: regAsset?.manifestUrl,
          variants: vars,
        };
      });
      return { items, source: 'supabase_live' };
    }
  }

  const apiLive = await fetchFromMenuApi();
  if (apiLive && apiLive.items.length > 0) {
    return { items: apiLive.items, source: 'supabase_live' };
  }
  return { items: REFERENCE_MENU, source: 'preview_catalog' };
}

export async function fetchPickupSlots(): Promise<LiveSlotsResponse> {
  if (supabase && isSupabaseConfigured) {
    const { data, error } = await supabase
      .from('pickup_slots')
      .select('id, slot_code, department, label, window_text, slot_status, sort_order, max_orders_per_slot, current_booked_count')
      .order('sort_order', { ascending: true });

    if (!error && data && data.length > 0) {
      const slots: PickupSlot[] = data.map((row: Record<string, unknown>) => {
        const cap = row.max_orders_per_slot != null ? Number(row.max_orders_per_slot) : null;
        const booked = Number(row.current_booked_count ?? 0);
        const remaining = cap && cap > 0 ? Math.max(cap - booked, 0) : null;
        const status = row.slot_status as PickupSlot['slotStatus'];
        return {
          id: String(row.slot_code || row.id),
          department: String(row.department),
          label: String(row.label),
          windowText: String(row.window_text),
          slotStatus: status,
          sortOrder: Number(row.sort_order ?? 0),
          maxOrdersPerSlot: cap,
          currentBookedCount: booked,
          remainingSlots: remaining,
          isFullyBooked: status !== 'OPEN' || (cap !== null && cap > 0 && booked >= cap),
        };
      });
      return { slots, source: 'supabase_live' };
    }
  }

  const apiLive = await fetchFromMenuApi();
  if (apiLive && apiLive.slots.length > 0) {
    return { slots: apiLive.slots, source: 'supabase_live' };
  }
  return { slots: REFERENCE_SLOTS, source: 'preview_catalog' };
}

export function subscribeToLiveCatalog(onChange: () => void): () => void {
  const timer = window.setInterval(onChange, 15_000);
  if (!supabase) {
    return () => window.clearInterval(timer);
  }
  const channel = supabase
    .channel('public_catalog_sync')
    .on('postgres_changes', { event: '*', schema: 'public', table: 'menu_items' }, onChange)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'pickup_slots' }, onChange)
    .subscribe();
  return () => {
    window.clearInterval(timer);
    void supabase?.removeChannel(channel);
  };
}

export interface CheckoutResponse {
  tokenCode: string;
  pickupPin?: string;
  trackingKey?: string;
  trackingUrl?: string;
  upiIntentUrl?: string | null;
  slotLabel?: string;
}

export async function submitCheckoutOrder(payload: {
  identity: GuestIdentity;
  slotId: string;
  items: CartEntry[];
  utrReference: string;
}): Promise<CheckoutResponse> {
  if (!isBackendApiConfigured) {
    throw new Error(
      'Backend API is not configured yet. Set VITE_API_BASE_URL to your deployed HTTPS Vercel Functions endpoint to submit live orders.'
    );
  }
  let idempotencyKey: string;
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    idempotencyKey = `checkout_${crypto.randomUUID()}`;
  } else {
    const bytes = new Uint8Array(12);
    crypto.getRandomValues(bytes);
    const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
    idempotencyKey = `checkout_${Date.now()}_${hex}`;
  }

  const res = await fetch(`${API_BASE_URL}/api/orders/checkout`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Idempotency-Key': idempotencyKey,
    },
    body: JSON.stringify({
      ...payload,
      paymentMethod: 'UPI',
    }),
  });
  if (!res.ok) {
    const errText = await res.text();
    let parsedMessage = errText;
    try {
      const json = JSON.parse(errText) as { error?: string };
      if (json.error) parsedMessage = json.error;
    } catch {
      // keep raw text fallback
    }
    throw new Error(parsedMessage || `Order submission failed (HTTP ${res.status}).`);
  }
  return (await res.json()) as CheckoutResponse;
}

export async function lookupTrackedOrder(
  tokenCode: string,
  pinOrKey: string,
  mode: 'pin' | 'key' = 'pin'
): Promise<TrackedOrder> {
  if (!isBackendApiConfigured) {
    throw new Error('Live order tracking requires VITE_API_BASE_URL pointing to your deployed backend.');
  }
  const param = mode === 'key' ? `key=${encodeURIComponent(pinOrKey)}` : `pin=${encodeURIComponent(pinOrKey)}`;
  const res = await fetch(`${API_BASE_URL}/api/orders/track?token=${encodeURIComponent(tokenCode)}&${param}`);
  if (!res.ok) {
    throw new Error('No order matched that token and verification key.');
  }
  return (await res.json()) as TrackedOrder;
}

export interface PaymentEvidenceResponse {
  ok: boolean;
  tokenCode: string;
  evidenceState: string;
  consistencyScore: number;
  checks: {
    amountMatches: boolean;
    statusPassed: boolean;
    recipientPassed: boolean;
    timestampPassed: boolean;
    duplicateClean: boolean;
    imageValid: boolean;
    confidenceOk: boolean;
  };
  extracted: {
    extractedAmountPaise: number | null;
    extractedUtr: string;
    paymentApp: string;
    paymentStatus: string;
    extractedVpa: string;
    extractedRecipient: string;
    extractedDate: string;
    extractedTime: string;
    effectiveUtr: string;
    ocrConfidence: number;
  };
  reasonCodes: string[];
  merchantConfirmed: boolean;
  message: string;
}

export async function submitPaymentEvidence(payload: {
  tokenCode: string;
  trackingKey: string;
  utrReference: string;
  imageBase64: string;
  ocrText: string;
  ocrConfidence: number;
  expectedTotalPaise: number;
}): Promise<PaymentEvidenceResponse> {
  const res = await fetch(`${API_BASE_URL}/api/payments/evidence`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  const json = (await res.json()) as PaymentEvidenceResponse & { error?: string };
  if (!res.ok) {
    throw new Error(json.error || `Payment evidence upload failed (HTTP ${res.status}).`);
  }
  return json;
}

export interface TopOrdererEntry {
  rank: number;
  displayName: string;
  customerType: string;
  department: string;
  orderCount: number;
  totalInr: number;
}

export async function fetchTopOrderers(): Promise<TopOrdererEntry[]> {
  try {
    const base = isBackendApiConfigured ? API_BASE_URL : '';
    const res = await fetch(`${base}/api/leaderboard`);
    if (!res.ok) return [];
    const json = (await res.json()) as { top10?: TopOrdererEntry[] };
    return Array.isArray(json.top10) ? json.top10 : [];
  } catch {
    return [];
  }
}
