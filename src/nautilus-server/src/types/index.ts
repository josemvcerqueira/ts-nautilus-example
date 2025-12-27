import type { Ed25519Keypair } from '@mysten/sui/keypairs/ed25519';

export const enum IntentScope {
  ProcessData = 0,
}

export type WeatherResponse = {
  location: string;
  temperature: number;
};

export type WeatherRequest = {
  location: string;
};

export type IntentMessage<T> = {
  intent: IntentScope;
  timestamp_ms: number;
  data: T;
};

export type ProcessedDataResponse<T> = {
  response: IntentMessage<T>;
  signature: string;
};

export type ProcessDataRequest<T> = {
  payload: T;
};

export type HealthCheckResponse = {
  pk: string;
  endpoints_status: Record<string, boolean>;
};

export type AttestationResponse = {
  pk: string;
  attestation_doc?: string;
  note?: string;
};

export type AppState = {
  keypair: Ed25519Keypair;
  publicKeyHex: string;
  apiKey: string;
};

export type WeatherApiResponse = {
  location: { name: string };
  current: { temp_c: number; last_updated_epoch: number };
};
