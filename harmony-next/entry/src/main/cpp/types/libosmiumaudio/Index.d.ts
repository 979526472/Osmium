export const create: () => Object | null;
export const reset: (decoder: Object) => void;
export const close: (decoder: Object) => void;
export const decode: (decoder: Object, data: ArrayBuffer | null, frames: number, fec: boolean) => ArrayBuffer | null;
