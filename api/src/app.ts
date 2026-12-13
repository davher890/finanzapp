import express, { type NextFunction, type Request, type Response } from 'express';
import cors from 'cors';
import multer from 'multer';
import { ZodError } from 'zod';
import { HttpError } from './lib/supabase.js';
import { authRouter } from './routes/auth.js';
import { accountsRouter } from './routes/accounts.js';
import { categoriesRouter } from './routes/categories.js';
import { transactionsRouter } from './routes/transactions.js';
import { reportsRouter } from './routes/reports.js';

const app = express();

const origins = (process.env.CORS_ORIGIN ?? '*').split(',').map((s) => s.trim());
app.use(cors({ origin: origins.includes('*') ? true : origins }));
app.use(express.json({ limit: '1mb' }));

app.get('/', (_req, res) => {
  res.json({ name: 'finanzapp-api', status: 'ok' });
});

// Las rutas se sirven en la raíz (desarrollo local, script de importación) y bajo /api
// (en el Worker de Cloudflare, donde la raíz es la web de Flutter).
const api = express.Router();
api.get('/health', (_req, res) => {
  res.json({ status: 'ok' });
});
api.use('/auth', authRouter);
api.use('/accounts', accountsRouter);
api.use('/categories', categoriesRouter);
api.use('/transactions', transactionsRouter);
api.use('/reports', reportsRouter);
app.use('/api', api);
app.use(api);

app.use((_req, res) => {
  res.status(404).json({ error: 'Ruta no encontrada' });
});

app.use((err: unknown, _req: Request, res: Response, _next: NextFunction) => {
  if (err instanceof ZodError) {
    res.status(400).json({ error: err.issues.map((i) => i.message).join('. '), issues: err.issues });
    return;
  }
  if (err instanceof HttpError) {
    res.status(err.status).json({ error: err.message });
    return;
  }
  if (err instanceof multer.MulterError) {
    res.status(400).json({ error: err.code === 'LIMIT_FILE_SIZE' ? 'El fichero supera los 4 MB' : err.message });
    return;
  }
  console.error(err);
  res.status(500).json({ error: 'Error interno del servidor' });
});

export default app;
