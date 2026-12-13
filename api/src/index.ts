import app from './app.js';

// Desarrollo local: npm run dev. En Cloudflare el punto de entrada es src/worker.ts.
const port = Number(process.env.PORT ?? 3000);
app.listen(port, () => console.log(`FinanzApp API escuchando en http://localhost:${port}`));
