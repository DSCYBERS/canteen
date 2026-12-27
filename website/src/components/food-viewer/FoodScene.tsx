import { Suspense, useEffect, useState } from 'react';
import { Canvas } from '@react-three/fiber';
import type { MenuItem } from '../../types/canteen';
import { AssetErrorBoundary } from './AssetErrorBoundary';
import { CameraController } from './CameraController';
import { DishModel } from './DishModel';
import { DishRotation } from './DishRotation';
import { FoodLighting } from './FoodLighting';
import { getViewerPerformanceProfile } from './PerformanceController';
import type { RenderingMode } from './ModelRegistry';
import { StaticFoodFallback } from './StaticFoodFallback';

export function FoodScene({
  dish,
  mode,
  modelUrl,
  heroImageUrl,
  explodedFactor,
}: {
  dish: MenuItem;
  mode: RenderingMode;
  modelUrl?: string | null;
  heroImageUrl: string;
  explodedFactor: number;
}) {
  const [profile] = useState(() => getViewerPerformanceProfile());
  const [isVisible, setIsVisible] = useState(true);

  useEffect(() => {
    const onVis = () => setIsVisible(!document.hidden);
    document.addEventListener('visibilitychange', onVis);
    return () => document.removeEventListener('visibilitychange', onVis);
  }, []);

  if (mode === 'MODE_C_STATIC' || !profile.webglSupported) {
    return <StaticFoodFallback dish={dish} heroUrl={heroImageUrl} />;
  }

  return (
    <AssetErrorBoundary fallback={<StaticFoodFallback dish={dish} heroUrl={heroImageUrl} />}>
      <Canvas
        dpr={profile.maxDpr}
        camera={{ position: [0, 0.25, 3.2], fov: 40 }}
        frameloop={isVisible ? 'always' : 'never'}
        gl={{ antialias: !profile.lowPowerDevice, powerPreference: 'high-performance' }}
        className="h-full w-full touch-pan-y"
      >
        <color attach="background" args={['#FFF5E3']} />
        <FoodLighting lowPower={profile.lowPowerDevice} />
        <Suspense fallback={null}>
          <DishRotation active={isVisible} reducedMotion={profile.prefersReducedMotion}>
            <DishModel
              modelUrl={mode === 'MODE_A_3D' ? modelUrl : null}
              heroImageUrl={heroImageUrl}
              explodedFactor={explodedFactor}
            />
          </DishRotation>
        </Suspense>
        <CameraController enableRotate={!profile.prefersReducedMotion} enableZoom={false} />
      </Canvas>
    </AssetErrorBoundary>
  );
}
