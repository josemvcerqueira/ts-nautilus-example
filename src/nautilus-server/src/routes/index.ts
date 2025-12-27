import { Hono } from 'hono';

import type { AppState } from '@/types/index.ts';

import { createEnclaveRoutes } from '@/routes/enclave.ts';
import { createWeatherRoutes } from '@/routes/weather.ts';

export const createRoutes = (state: AppState): Hono => {
  const app = new Hono();

  app.route('/', createEnclaveRoutes(state));
  app.route('/', createWeatherRoutes(state));

  return app;
};
