# Smart Canteen — API Contract & Role Permission Matrix

## Production Endpoints (`https://dscybercanteen.vercel.app`)

| Method | Route | Auth | Purpose |
|---|---|---|---|
| `GET` | `/api/health` | Public | Honest API, Supabase DB, and auth readiness check |
| `GET` | `/api/menu` | Public | Live menu categories, 77 dishes, variants, and pickup slots |
| `PATCH` | `/api/menu` | `X-Staff-Sync-Key` | Staff menu availability/price & pickup slot status updates from Android APK |
| `POST` | `/api/orders/checkout` | Public Guest + `X-Idempotency-Key` | Server-authoritative UPI order creation, atomic slot reservation, token/PIN/trackingKey generation |
| `GET` | `/api/orders/track` | `token` + (`key` or `pin`) | Privacy-safe 5-stage guest order tracking |
| `POST` | `/api/payments/evidence` | `tokenCode` + `trackingKey` | Gateway-free UPI screenshot upload, SHA-256 & perceptual hash, OCR screening, private storage |
| `GET` | `/api/orders` | `X-Staff-Sync-Key` | Fetch recent website/POS orders + payment evidence for Android staff app |
| `PATCH` | `/api/orders` | `X-Staff-Sync-Key` | Push Layer-7 cashier confirmation & kitchen/collection status updates from Android APK |
| `POST` | `/api/payments/webhook` | HMAC-SHA256 | Optional future signed UPI webhook handler |

## Role Permission Matrix (8 Staff Roles + Guest)
Enforced in `website/api/_lib/stateMachines.js` and `app/src/main/java/com/example/data/StaffRbac.kt`:
- **INSTITUTION_ADMIN:** Institutional dashboard, reports & audits, accounting/finance, GST compliance, payment ledger, analytics, staff management.
- **CANTEEN_OWNER:** Full operational, financial, menu, slot, inventory, kitchen, POS, and sync settings access.
- **MANAGER:** Orders, POS, kitchen, menu & slots, inventory, collection, payment ledger, staff management, reports, sync settings.
- **HEAD_CHEF:** Dashboard, kitchen KDS, inventory, menu & slots, analytics.
- **KITCHEN_STAFF:** Kitchen KDS, collection counter.
- **CASHIER:** Dashboard, orders, POS billing, payment ledger, collection counter.
- **ACCOUNTANT:** Dashboard, accounting/finance, GST compliance, payment ledger, reports & audits, analytics.
- **COLLECTION_STAFF:** Orders, collection counter, kitchen KDS.
- **GUEST_CUSTOMER:** No staff routes; public menu, guest checkout, and private token/key tracking only.
