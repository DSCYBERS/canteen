import type { RenderingMode } from './ModelRegistry';

export function RenderingModeSelector({
  mode,
  has3dModel,
  webglSupported,
  onSelect,
}: {
  mode: RenderingMode;
  has3dModel: boolean;
  webglSupported: boolean;
  onSelect: (next: RenderingMode) => void;
}) {
  const options: Array<{ id: RenderingMode; label: string; enabled: boolean }> = [
    { id: 'MODE_A_3D', label: '3D Model', enabled: has3dModel && webglSupported },
    { id: 'MODE_B_2_5D', label: '2.5D Interactive', enabled: webglSupported },
    { id: 'MODE_C_STATIC', label: 'Photo', enabled: true },
  ];

  return (
    <div className="inline-flex rounded-full bg-creamDeep p-1 ring-1 ring-forest/10" role="group" aria-label="Rendering mode">
      {options.map((opt) => {
        if (!opt.enabled && opt.id === 'MODE_A_3D') return null;
        const active = mode === opt.id;
        return (
          <button
            key={opt.id}
            type="button"
            disabled={!opt.enabled}
            onClick={() => onSelect(opt.id)}
            className={`min-h-[30px] rounded-full px-3 text-[11px] font-bold transition ${
              active
                ? 'bg-forest text-lime shadow-sm'
                : 'text-forest/70 hover:text-forest disabled:opacity-40'
            }`}
          >
            {opt.label}
          </button>
        );
      })}
    </div>
  );
}
