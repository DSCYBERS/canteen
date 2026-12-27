import { useRef, type ReactNode } from 'react';
import { useFrame } from '@react-three/fiber';
import type * as THREE from 'three';

export function DishRotation({
  active,
  reducedMotion,
  children,
}: {
  active: boolean;
  reducedMotion: boolean;
  children: ReactNode;
}) {
  const groupRef = useRef<THREE.Group>(null);

  useFrame((_, delta) => {
    if (!active || reducedMotion || !groupRef.current) return;
    groupRef.current.rotation.y = Math.sin(performance.now() * 0.00045) * 0.14;
    void delta;
  });

  return <group ref={groupRef}>{children}</group>;
}
