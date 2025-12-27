export const env = {
  PORT: Number(Bun.env.PORT) || 3000,
  HOST: Bun.env.HOST ?? '0.0.0.0',
  API_KEY: Bun.env.API_KEY ?? '',
};
