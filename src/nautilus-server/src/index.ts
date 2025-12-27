import { Hono } from 'hono';
import { cors } from 'hono/cors';
import { Ed25519Keypair } from '@mysten/sui/keypairs/ed25519';

import { env } from '@/config/env.ts';
import { createRoutes } from '@/routes/index.ts';
import type { AppState } from '@/types/index.ts';

const createApp = (state: AppState): Hono => {
  const app = new Hono();

  app.use('/*', cors());
  app.route('/', createRoutes(state));

  return app;
};

const main = (): { port: number; hostname: string; fetch: Hono['fetch'] } => {
  const keypair = Ed25519Keypair.generate();
  const publicKeyHex = Buffer.from(keypair.getPublicKey().toRawBytes()).toString('hex');

  const state: AppState = {
    keypair,
    publicKeyHex,
    apiKey: env.API_KEY,
  };

  console.log('='.repeat(60));
  console.log('Nautilus Server (Bun + Hono)');
  console.log('='.repeat(60));
  console.log('Public Key (hex):', publicKeyHex);
  console.log('='.repeat(60));
  console.log(`\nServer running at http://${env.HOST}:${env.PORT}`);

  const app = createApp(state);

  return {
    port: env.PORT,
    hostname: env.HOST,
    fetch: app.fetch,
  };
};

export default main();
