import type { NextFunction, Request, Response } from 'express';
import { sb } from './auth.js';

declare global {
  namespace Express {
    interface Request {
      accountId?: number;
    }
  }
}

/** Cabecera con la cuenta o tarjeta seleccionada en la app. */
export const ACCOUNT_HEADER = 'x-account-id';

async function resolveAccount(req: Request): Promise<number | null | 'invalid'> {
  const raw = req.header(ACCOUNT_HEADER);
  if (!raw) return null;
  const id = Number(raw);
  if (!Number.isInteger(id) || id <= 0) return 'invalid';
  // RLS: solo encuentra la cuenta si es del usuario.
  const { data, error } = await sb(req).from('accounts').select('id').eq('id', id).maybeSingle();
  if (error || !data) return 'invalid';
  return id;
}

/** Exige una cuenta o tarjeta válida del usuario (cabecera X-Account-Id) y la deja en req.accountId. */
export async function requireAccount(req: Request, res: Response, next: NextFunction) {
  const id = await resolveAccount(req);
  if (id === null) {
    res.status(400).json({ error: 'Selecciona una cuenta o tarjeta' });
    return;
  }
  if (id === 'invalid') {
    res.status(404).json({ error: 'Cuenta o tarjeta no encontrada' });
    return;
  }
  req.accountId = id;
  next();
}

/** Como requireAccount, pero sin cabecera se sigue sin filtrar por cuenta. */
export async function optionalAccount(req: Request, res: Response, next: NextFunction) {
  const id = await resolveAccount(req);
  if (id === 'invalid') {
    res.status(404).json({ error: 'Cuenta o tarjeta no encontrada' });
    return;
  }
  if (id !== null) req.accountId = id;
  next();
}

export function accountId(req: Request): number {
  if (req.accountId == null) throw new Error('requireAccount no aplicado');
  return req.accountId;
}
