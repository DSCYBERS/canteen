import { useEffect, useRef } from 'react';
import gsap from 'gsap';

export function ConstructionTimeline({
  progress,
  onChangeProgress,
  reducedMotion,
}: {
  progress: number;
  onChangeProgress: (val: number) => void;
  reducedMotion: boolean;
}) {
  const barRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!barRef.current || reducedMotion) return;
    gsap.to(barRef.current, {
      scaleX: Math.max(0.05, progress),
      duration: 0.25,
      ease: 'power2.out',
      transformOrigin: 'left center',
    });
  }, [progress, reducedMotion]);

  return (
    <div className="space-y-1.5 rounded-2xl border border-forest/10 bg-white px-3.5 py-2.5">
      <div className="flex items-center justify-between text-[11px] font-bold text-forest">
        <span>Assembly Scrub</span>
        <span className="tabular-nums text-brandGreen">{Math.round(progress * 100)}%</span>
      </div>
      <input
        type="range"
        min={0}
        max={1}
        step={0.05}
        value={progress}
        aria-label="Scrub dish assembly timeline"
        onChange={(e) => onChangeProgress(Number(e.target.value))}
        className="w-full accent-forest"
      />
      <div className="h-1 w-full overflow-hidden rounded-full bg-creamDeep">
        <div
          ref={barRef}
          className="h-full w-full rounded-full bg-forest"
          style={reducedMotion ? { transform: `scaleX(${progress})`, transformOrigin: 'left center' } : undefined}
        />
      </div>
    </div>
  );
}
