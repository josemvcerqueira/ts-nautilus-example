import { Hono } from 'hono';

import { env } from '@/config/env.ts';
import {
  IntentScope,
  type AppState,
  type ProcessDataRequest,
  type WeatherApiResponse,
  type WeatherRequest,
  type WeatherResponse,
} from '@/types/index.ts';
import { toSignedResponse } from '@/utils/index.ts';

const ONE_HOUR_MS = 3_600_000;

export const createWeatherRoutes = (state: AppState): Hono => {
  const app = new Hono();

  app.post('/process_data', async (c) => {
    const body = (await c.req.json()) as ProcessDataRequest<WeatherRequest>;
    const location = body.payload?.location;

    if (!location) {
      return c.json({ error: 'Missing location in payload' }, 400);
    }

    if (!env.API_KEY) {
      return c.json({ error: 'API_KEY environment variable not set' }, 500);
    }

    const url = `https://api.weatherapi.com/v1/current.json?key=${env.API_KEY}&q=${encodeURIComponent(location)}`;

    const res = await fetch(url);
    if (!res.ok) {
      return c.json({ error: 'Weather API request failed' }, 500);
    }

    const json = (await res.json()) as WeatherApiResponse;

    const data: WeatherResponse = {
      location: json.location.name,
      temperature: Math.floor(json.current.temp_c),
    };
    const lastUpdatedTimestampMs = json.current.last_updated_epoch * 1000;
    const currentTimestamp = Date.now();

    if (lastUpdatedTimestampMs + ONE_HOUR_MS < currentTimestamp) {
      return c.json({ error: 'Weather data is stale (older than one hour)' }, 400);
    }

    const response = await toSignedResponse({
      data,
      keypair: state.keypair,
      timestampMs: lastUpdatedTimestampMs,
      intentScope: IntentScope.ProcessData,
    });

    return c.json(response);
  });

  return app;
};
