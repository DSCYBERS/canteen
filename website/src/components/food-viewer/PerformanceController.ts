export interface ViewerPerformanceProfile {
  webglSupported: boolean;
  prefersReducedMotion: boolean;
  lowPowerDevice: boolean;
  maxDpr: [number, number];
}

export function detectWebGLSupport(): boolean {
  if (typeof document === 'undefined') return false;
  try {
    const canvas = document.createElement('canvas');
    return Boolean(
      window.WebGLRenderingContext &&
        (canvas.getContext('webgl2') || canvas.getContext('webgl') || canvas.getContext('experimental-webgl'))
    );
  } catch {
    return false;
  }
}

export function getViewerPerformanceProfile(): ViewerPerformanceProfile {
  const prefersReducedMotion =
    typeof window !== 'undefined' &&
    window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
  const hwConcurrency = typeof navigator !== 'undefined' ? navigator.hardwareConcurrency || 4 : 4;
  const deviceMem = typeof navigator !== 'undefined' ? (navigator as unknown as { deviceMemory?: number }).deviceMemory || 4 : 4;
  const lowPowerDevice = hwConcurrency <= 2 || deviceMem <= 2;

  return {
    webglSupported: detectWebGLSupport(),
    prefersReducedMotion: Boolean(prefersReducedMotion),
    lowPowerDevice,
    maxDpr: lowPowerDevice ? [1, 1.25] : [1, 1.75],
  };
}
