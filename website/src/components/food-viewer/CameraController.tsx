import { OrbitControls } from '@react-three/drei';

export function CameraController({
  enableRotate = true,
  enableZoom = false,
}: {
  enableRotate?: boolean;
  enableZoom?: boolean;
}) {
  return (
    <OrbitControls
      enablePan={false}
      enableZoom={enableZoom}
      enableRotate={enableRotate}
      minPolarAngle={Math.PI / 3.2}
      maxPolarAngle={Math.PI / 1.85}
      minAzimuthAngle={-Math.PI / 3}
      maxAzimuthAngle={Math.PI / 3}
      dampingFactor={0.08}
      enableDamping
    />
  );
}
