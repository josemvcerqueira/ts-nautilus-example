import { Hono } from 'hono';

import type { AppState, AttestationResponse, HealthCheckResponse } from '@/types/index.ts';
import { checkEndpointHealth, loadAllowedEndpoints } from '@/utils/index.ts';

export const createEnclaveRoutes = (state: AppState): Hono => {
  const app = new Hono();

  app.get('/', (c) => c.text('Pong!'));

  app.get('/get_attestation', (c) => {
    const response: AttestationResponse = {
      pk: state.publicKeyHex,
      note: 'Local dev mode - real attestation requires Nitro Enclave NSM driver',
    };
    return c.json(response);
  });

  app.get('/health_check', async (c) => {
    const endpoints = loadAllowedEndpoints();
    const statusEntries = await Promise.all(
      endpoints.map(async (endpoint) => {
        const isHealthy = await checkEndpointHealth(endpoint);
        return [endpoint, isHealthy] as const;
      })
    );

    const response: HealthCheckResponse = {
      pk: state.publicKeyHex,
      endpoints_status: Object.fromEntries(statusEntries),
    };

    return c.json(response);
  });

  return app;
};
