/**
 * Punto de entrada en Cloudflare Workers: la misma app Express, gracias a nodejs_compat.
 * Las variables y secretos del Worker (SUPABASE_URL, SUPABASE_ANON_KEY, APP_URL…) llegan a process.env.
 * Las peticiones a /api/* llegan aquí; el resto lo sirve Cloudflare desde la web de Flutter (ver wrangler.jsonc).
 */
import { httpServerHandler } from 'cloudflare:node';
import app from './app.js';

const PORT = 3000;
app.listen(PORT);

export default httpServerHandler({ port: PORT });
