import { foodImageForCategory, type MenuItem } from '../../types/canteen';

export function StaticFoodFallback({
  dish,
  heroUrl,
  className = '',
}: {
  dish: MenuItem;
  heroUrl?: string;
  className?: string;
}) {
  const src = heroUrl || dish.imageUrl || foodImageForCategory(dish.category);
  return (
    <div className={`relative h-full w-full overflow-hidden bg-creamDeep ${className}`}>
      <img
        src={src}
        alt={`${dish.name} — ${dish.category}`}
        onError={(e) => {
          e.currentTarget.src = foodImageForCategory(dish.category);
        }}
        className="h-full w-full object-cover"
      />
    </div>
  );
}
