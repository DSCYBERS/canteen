import { Suspense } from 'react';
import { useGLTF } from '@react-three/drei';
import { useSafeFoodTexture } from './TextureLoader';

function GlbDishMesh({ modelUrl }: { modelUrl: string }) {
  const { scene } = useGLTF(modelUrl);
  return <primitive object={scene} scale={1.35} position={[0, -0.35, 0]} />;
}

export function DishModel({
  modelUrl,
  heroImageUrl,
  explodedFactor,
}: {
  modelUrl?: string | null;
  heroImageUrl: string;
  explodedFactor: number;
}) {
  const texture = useSafeFoodTexture(heroImageUrl);

  if (modelUrl) {
    return (
      <Suspense fallback={null}>
        <GlbDishMesh modelUrl={modelUrl} />
      </Suspense>
    );
  }

  // Photorealistic 2.5D layered card with subtle depth and natural matte finish
  return (
    <group position={[0, 0.05, 0]}>
      <mesh position={[0, 0, -0.08 * (1 + explodedFactor * 2)]}>
        <planeGeometry args={[2.55, 1.85]} />
        <meshStandardMaterial color="#153F32" roughness={0.88} metalness={0.05} transparent opacity={0.14} />
      </mesh>
      <mesh position={[0, 0, 0.04 * (1 + explodedFactor * 1.5)]}>
        <planeGeometry args={[2.45, 1.75]} />
        {texture ? (
          <meshStandardMaterial map={texture} roughness={0.62} metalness={0.02} />
        ) : (
          <meshStandardMaterial color="#FFF5E3" roughness={0.8} />
        )}
      </mesh>
    </group>
  );
}
