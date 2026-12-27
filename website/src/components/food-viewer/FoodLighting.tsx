import { ContactShadows, Environment } from '@react-three/drei';

export function FoodLighting({ lowPower = false }: { lowPower?: boolean }) {
  return (
    <>
      <ambientLight intensity={0.75} color="#FFF5E3" />
      <directionalLight
        position={[3.5, 5.5, 4]}
        intensity={1.35}
        color="#FFF9EF"
        castShadow={!lowPower}
      />
      <directionalLight position={[-3.5, 2.5, -2]} intensity={0.45} color="#C9F45B" />
      {!lowPower && <Environment preset="studio" environmentIntensity={0.35} />}
      <ContactShadows
        position={[0, -1.15, 0]}
        opacity={0.32}
        scale={5.5}
        blur={2.4}
        far={3}
        color="#153F32"
      />
    </>
  );
}
