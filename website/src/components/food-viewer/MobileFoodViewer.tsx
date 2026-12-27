import { useEffect, useState } from 'react';
import type { MenuItem } from '../../types/canteen';
import { ConstructionTimeline } from './ConstructionTimeline';
import { ExplodedView } from './ExplodedView';
import { FoodScene } from './FoodScene';
import {
  fetchDishConstruction,
  fetchDishManifest,
  type DishAssetManifest,
  type DishConstructionSpec,
  type RenderingMode,
} from './ModelRegistry';
import { getViewerPerformanceProfile } from './PerformanceController';
import { RenderingModeSelector } from './RenderingModeSelector';

export function MobileFoodViewer({
  dish,
  manifestUrl,
}: {
  dish: MenuItem;
  manifestUrl?: string;
}) {
  const [profile] = useState(() => getViewerPerformanceProfile());
  const [manifest, setManifest] = useState<DishAssetManifest | null>(null);
  const [construction, setConstruction] = useState<DishConstructionSpec | null>(null);
  const [mode, setMode] = useState<RenderingMode>('MODE_C_STATIC');
  const [exploded, setExploded] = useState(false);
  const [scrub, setScrub] = useState(0);

  useEffect(() => {
    if (!manifestUrl) {
      setManifest(null);
      setConstruction(null);
      return;
    }
    let cancelled = false;
    void fetchDishManifest(manifestUrl).then((m) => {
      if (cancelled || !m) return;
      setManifest(m);
      setMode(
        m.threeDModelAvailable && profile.webglSupported
          ? 'MODE_A_3D'
          : 'MODE_C_STATIC'
      );
      if (m.assets.constructionJson) {
        void fetchDishConstruction(m.assets.constructionJson).then((c) => {
          if (!cancelled && c) setConstruction(c);
        });
      }
    });
    return () => {
      cancelled = true;
    };
  }, [manifestUrl, profile.webglSupported]);

  const heroUrl = manifest?.assets.heroWebp || dish.imageUrl || '/assets/food/hero.jpg';
  const layers = construction?.layers ?? [];
  const effectiveExploded = exploded || scrub > 0.35;

  return (
    <div className="space-y-3">
      <div className="relative aspect-[16/10] w-full overflow-hidden bg-creamDeep">
        <FoodScene
          dish={dish}
          mode={mode}
          modelUrl={manifest?.assets.modelGlb}
          heroImageUrl={heroUrl}
          explodedFactor={effectiveExploded ? Math.max(0.5, scrub) : scrub}
        />
        <div className="absolute bottom-3 left-3 z-10">
          <RenderingModeSelector
            mode={mode}
            has3dModel={Boolean(manifest?.threeDModelAvailable)}
            webglSupported={profile.webglSupported}
            onSelect={setMode}
          />
        </div>
      </div>

      {layers.length > 0 && (
        <div className="space-y-2.5 px-5 pt-1">
          <ConstructionTimeline
            progress={scrub}
            onChangeProgress={(val) => {
              setScrub(val);
              setExploded(val > 0.35);
            }}
            reducedMotion={profile.prefersReducedMotion}
          />
          <ExplodedView
            layers={layers}
            exploded={effectiveExploded}
            onToggle={() => {
              const next = !effectiveExploded;
              setExploded(next);
              setScrub(next ? 1 : 0);
            }}
          />
        </div>
      )}
    </div>
  );
}
