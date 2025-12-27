import { bcs } from '@mysten/sui/bcs';

// Temperature is stored as (temp + 128) to handle negative values in u8 range
// This gives us -128 to +127 range which covers all realistic temperatures
const WeatherResponseBcs = bcs.struct('WeatherResponse', {
  location: bcs.string(),
  temperature: bcs.u8(),
});

export const IntentMessageBcs = bcs.struct('IntentMessage', {
  intent: bcs.u8(),
  timestamp_ms: bcs.u64(),
  data: WeatherResponseBcs,
});
