import type { DishConstructionLayer } from './ModelRegistry';

export function IngredientLayer({
  layer,
  index,
  total,
  exploded,
}: {
  layer: DishConstructionLayer;
  index: number;
  total: number;
  exploded: boolean;
}) {
  const spread = exploded ? 1 : 0;
  const translateY = spread * (layer.offsetY * 0.45);
  const stepDelay = index * 55;

  return (
    <div
      style={{
        transform: `translateY(${translateY}px)`,
        transition: `transform 380ms cubic-bezier(0.22, 1, 0.36, 1) ${stepDelay}ms`,
      }}
      className="flex items-center justify-between gap-2 rounded-xl border border-forest/10 bg-white/95 px-3 py-2 text-xs shadow-sm"
    >
      <span className="inline-flex items-center gap-2 font-bold text-forest">
        <span className="flex h-5 w-5 items-center justify-center rounded-full bg-forest text-[10px] font-extrabold text-lime">
          {index + 1}
        </span>
        {layer.label}
      </span>
      <span className="text-[10px] font-semibold text-forest/55">
        Layer {index + 1}/{total}
      </span>
    </div>
  );
}
