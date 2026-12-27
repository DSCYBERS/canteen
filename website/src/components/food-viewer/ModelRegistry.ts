export type RenderingMode = 'MODE_A_3D' | 'MODE_B_2_5D' | 'MODE_C_STATIC';

export interface DishConstructionLayer {
  id: string;
  label: string;
  offsetY: number;
}

export interface DishAssetManifest {
  dishId: string;
  dishName: string;
  category: string;
  priceInr: number;
  renderingMode: RenderingMode;
  threeDModelAvailable: boolean;
  qualityScore: number;
  assets: {
    heroWebp?: string;
    heroAvif?: string;
    mobileWebp?: string;
    thumbnailWebp?: string;
    fallbackWebp?: string;
    transparentPng?: string;
    modelGlb?: string | null;
    constructionJson?: string;
    recipeJson?: string;
    licenseJson?: string;
  };
}

export interface DishConstructionSpec {
  dishId: string;
  dishName: string;
  category: string;
  renderingMode: RenderingMode;
  animationType: string;
  layers: DishConstructionLayer[];
}

const manifestCache = new Map<string, DishAssetManifest | null>();
const constructionCache = new Map<string, DishConstructionSpec | null>();

export async function fetchDishManifest(manifestUrl: string): Promise<DishAssetManifest | null> {
  if (manifestCache.has(manifestUrl)) {
    return manifestCache.get(manifestUrl) ?? null;
  }
  try {
    const res = await fetch(manifestUrl, { cache: 'force-cache' });
    if (!res.ok) {
      manifestCache.set(manifestUrl, null);
      return null;
    }
    const json = (await res.json()) as DishAssetManifest;
    manifestCache.set(manifestUrl, json);
    return json;
  } catch {
    manifestCache.set(manifestUrl, null);
    return null;
  }
}

export async function fetchDishConstruction(constructionUrl: string): Promise<DishConstructionSpec | null> {
  if (constructionCache.has(constructionUrl)) {
    return constructionCache.get(constructionUrl) ?? null;
  }
  try {
    const res = await fetch(constructionUrl, { cache: 'force-cache' });
    if (!res.ok) {
      constructionCache.set(constructionUrl, null);
      return null;
    }
    const json = (await res.json()) as DishConstructionSpec;
    constructionCache.set(constructionUrl, json);
    return json;
  } catch {
    constructionCache.set(constructionUrl, null);
    return null;
  }
}
