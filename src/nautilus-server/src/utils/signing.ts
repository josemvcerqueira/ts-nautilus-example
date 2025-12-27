import type { Ed25519Keypair } from '@mysten/sui/keypairs/ed25519';

import { IntentScope, type ProcessedDataResponse, type WeatherResponse } from '@/types/index.ts';
import { IntentMessageBcs } from '@/utils/bcs.ts';

export const toSignedResponse = async <T extends WeatherResponse>(args: {
  data: T;
  keypair: Ed25519Keypair;
  timestampMs: number;
  intentScope?: IntentScope;
}): Promise<ProcessedDataResponse<T>> => {
  const { data, keypair, timestampMs, intentScope = IntentScope.ProcessData } = args;

  // Offset temperature by 128 to handle negative values (stored as u8)
  const offsetTemperature = data.temperature + 128;

  const intentMessage = {
    intent: intentScope,
    timestamp_ms: BigInt(timestampMs),
    data: {
      location: data.location,
      temperature: offsetTemperature,
    },
  };

  const serialized = IntentMessageBcs.serialize(intentMessage).toBytes();
  const signature = await keypair.sign(serialized);
  const signatureHex = Buffer.from(signature).toString('hex');

  return {
    response: {
      intent: intentScope,
      timestamp_ms: timestampMs,
      data,
    },
    signature: signatureHex,
  };
};
