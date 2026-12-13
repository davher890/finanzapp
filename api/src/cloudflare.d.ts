// Tipos mínimos del módulo de Cloudflare que adapta un servidor HTTP de Node a un Worker.
declare module 'cloudflare:node' {
  export function httpServerHandler(options: { port: number }): unknown;
}
