export type AppLanguage = 'en' | 'gu' | 'hi';

export type CustomerType = 'STUDENT' | 'FACULTY_STAFF' | 'VISITOR';

export type SlotStatus =
  | 'OPEN'
  | 'MANUALLY_PAUSED'
  | 'CLOSED'
  | 'EXPIRED'
  | 'HOLIDAY'
  | 'TEMPORARILY_UNAVAILABLE';

export type OrderStatus =
  | 'PAYMENT_PENDING'
  | 'PAYMENT_UNDER_REVIEW'
  | 'PAYMENT_VERIFIED'
  | 'CONFIRMED'
  | 'SCHEDULED'
  | 'PREPARING'
  | 'PARTIALLY_PREPARED'
  | 'READY'
  | 'COLLECTED'
  | 'DELAYED'
  | 'CANCELLED'
  | 'REFUND_PENDING'
  | 'REFUNDED'
  | 'RESCHEDULE_REQUIRED';

export interface MenuVariant {
  label: string;
  priceDeltaInr: number;
}

export interface MenuItem {
  id: string;
  name: string;
  category: string;
  description: string;
  priceInr: number;
  prepMinutes: number;
  jainAvailable: boolean;
  bestseller: boolean;
  available: boolean;
  imageUrl?: string;
  thumbnailUrl?: string;
  manifestUrl?: string;
  variants: MenuVariant[];
  servingUnit?: string;
  priceNeedsConfirmation?: boolean;
  unverifiedVariants?: string[];
  recipeVerified?: boolean;
}

export interface PickupSlot {
  id: string;
  department: string;
  label: string;
  windowText: string;
  slotStatus: SlotStatus;
  sortOrder: number;
  maxOrdersPerSlot?: number | null;
  currentBookedCount?: number;
  remainingSlots?: number | null;
  isFullyBooked?: boolean;
}

export interface CartEntry {
  key: string;
  item: MenuItem;
  variantLabel: string;
  variantDeltaInr: number;
  addCheese: boolean;
  jainPrep: boolean;
  extraChutney: boolean;
  spiceLevel: 'Mild' | 'Medium' | 'Spicy';
  quantity: number;
}

export interface GuestIdentity {
  customerType: CustomerType;
  fullName: string;
  mobileNumber: string;
  email: string;
  enrollmentNo: string;
  studentIdNo: string;
  course: string;
  semester: string;
}

export interface TrackingMilestone {
  step: number;
  label: string;
  completed: boolean;
}

export interface TrackedOrder {
  tokenCode: string;
  orderStatus: OrderStatus;
  paymentMethod?: 'UPI';
  paymentState: 'SUSPICIOUS' | 'UNVERIFIED' | 'CONFIRMED';
  merchantConfirmed: boolean;
  slotLabel: string;
  slotWindow?: string;
  totalInr: number;
  itemsSummary: string;
  milestones?: TrackingMilestone[];
  updatedAt: string;
}

export function foodImageForCategory(category: string): string {
  const cat = category.toLowerCase();
  if (cat.includes('burger')) return '/assets/food/burger.jpg';
  if (cat.includes('beverage') || cat.includes('maska')) return '/assets/food/beverages.jpg';
  if (cat.includes('chinese') || cat.includes('maggi') || cat.includes('pulav') || cat.includes('paratha')) {
    return '/assets/food/meals.jpg';
  }
  if (cat.includes('sandwich')) return '/assets/food/hero.jpg';
  return '/assets/food/snacks.jpg';
}

const DISH_IMAGE_RULES: Array<[RegExp, string]> = [
  [/vadapav|vada pav/i, 'https://images.unsplash.com/photo-1606491956689-2ea866880c84?auto=format&fit=crop&w=640&q=80'],
  [/dabeli/i, 'https://images.unsplash.com/photo-1626132647523-66f5bf380027?auto=format&fit=crop&w=640&q=80'],
  [/samosa/i, 'https://images.unsplash.com/photo-1601050690597-df0568f70950?auto=format&fit=crop&w=640&q=80'],
  [/kachori/i, 'https://images.unsplash.com/photo-1630383249896-424e482df921?auto=format&fit=crop&w=640&q=80'],
  [/poha/i, 'https://images.unsplash.com/photo-1589301760014-d929f3979dbc?auto=format&fit=crop&w=640&q=80'],
  [/bhel|sev puri|dahi puri|papdi|chaat|chutney puri/i, 'https://images.unsplash.com/photo-1606491956689-2ea866880c84?auto=format&fit=crop&w=640&q=80'],
  [/manchurian|paneer chilli/i, 'https://images.unsplash.com/photo-1626776876729-bab4369a5a5a?auto=format&fit=crop&w=640&q=80'],
  [/fried rice|pulav/i, 'https://images.unsplash.com/photo-1603133872878-684f208fb84b?auto=format&fit=crop&w=640&q=80'],
  [/noodles|maggi/i, 'https://images.unsplash.com/photo-1612929633738-8fe44f7ec841?auto=format&fit=crop&w=640&q=80'],
  [/pasta/i, 'https://images.unsplash.com/photo-1621996346565-e3dbc646d9a9?auto=format&fit=crop&w=640&q=80'],
  [/burger/i, 'https://images.unsplash.com/photo-1568901346375-23c9450c58cd?auto=format&fit=crop&w=640&q=80'],
  [/paratha/i, 'https://images.unsplash.com/photo-1626074353765-517a681e40be?auto=format&fit=crop&w=640&q=80'],
  [/coffee/i, 'https://images.unsplash.com/photo-1509042239860-f550ce710b93?auto=format&fit=crop&w=640&q=80'],
  [/tea|chai/i, 'https://images.unsplash.com/photo-1571934811356-5cc061b6821f?auto=format&fit=crop&w=640&q=80'],
  [/maska|bun/i, 'https://images.unsplash.com/photo-1509440159596-0249088772ff?auto=format&fit=crop&w=640&q=80'],
  [/puff/i, 'https://images.unsplash.com/photo-1555507036-ab1f4038808a?auto=format&fit=crop&w=640&q=80'],
  [/fries/i, 'https://images.unsplash.com/photo-1576107232684-1279f390859f?auto=format&fit=crop&w=640&q=80'],
  [/momos/i, 'https://images.unsplash.com/photo-1534422298391-e4f8c172dddb?auto=format&fit=crop&w=640&q=80'],
  [/chocolate.*sandwich|jam.*sandwich|jam.*toast/i, 'https://images.unsplash.com/photo-1484723091739-30a097e8f929?auto=format&fit=crop&w=640&q=80'],
  [/sandwich|toast|grill/i, 'https://images.unsplash.com/photo-1528735602780-2552fd46c7af?auto=format&fit=crop&w=640&q=80'],
];

export function foodImageForDish(dishName: string, category: string): string {
  for (const [pattern, url] of DISH_IMAGE_RULES) {
    if (pattern.test(dishName)) return url;
  }
  return foodImageForCategory(category);
}

export function unitPricePaise(entry: CartEntry): number {
  const inr =
    entry.item.priceInr +
    entry.variantDeltaInr +
    (entry.addCheese ? 20 : 0) +
    (entry.extraChutney ? 10 : 0);
  return Math.round(inr * 100);
}

export function unitPriceInr(entry: CartEntry): number {
  return Math.round(unitPricePaise(entry) / 100);
}

export function lineTotalPaise(entry: CartEntry): number {
  return unitPricePaise(entry) * entry.quantity;
}

export function lineTotalInr(entry: CartEntry): number {
  return Math.round(lineTotalPaise(entry) / 100);
}

export function validateGuestIdentity(id: GuestIdentity): string | null {
  if (id.fullName.trim().length < 2) return 'Full name is required (at least 2 characters).';
  const digits = id.mobileNumber.replace(/\D/g, '');
  if (digits.length > 0 && digits.length < 10) return 'Enter a valid 10-digit mobile number or leave it blank.';
  const email = id.email.trim();
  if (email.length > 0 && (!email.includes('@') || !email.includes('.'))) {
    return 'Enter a valid email address or leave it blank.';
  }
  return null;
}
