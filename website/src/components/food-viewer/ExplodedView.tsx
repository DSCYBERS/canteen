import type { DishConstructionLayer } from './ModelRegistry';
import { IngredientLayer } from './IngredientLayer';

export function ExplodedView({
  layers,
  exploded,
  onToggle,
}: {
  layers: DishConstructionLayer[];
  exploded: boolean;
  onToggle: () => void;
}) {
  if (layers.length === 0) return null;

  return (
    <div className="space-y-2 rounded-2xl border border-forest/10 bg-cream/70 p-3">
      <div className="flex items-center justify-between gap-2">
        <p className="text-[11px] font-bold uppercase tracking-wider text-forest">
          Verified Dish Layers
        </p>
        <button
          type="button"
          onClick={onToggle}
          className="min-h-[34px] rounded-full bg-forest px-3 text-[11px] font-bold text-lime transition active:scale-95"
        >
          {exploded ? 'Collapse Layers' : 'Explode View'}
        </button>
      </div>
      <div className="space-y-1.5">
        {layers.map((layer, idx) => (
          <IngredientLayer
            key={layer.id}
            layer={layer}
            index={idx}
            total={layers.length}
            exploded={exploded}
          />
        ))}
      </div>
    </div>
  );
}
