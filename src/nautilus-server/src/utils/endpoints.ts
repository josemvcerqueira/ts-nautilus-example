// Allowed endpoints for the weather example
// These are configured at build time and must match allowed_endpoints.yaml
const ALLOWED_ENDPOINTS = ['api.weatherapi.com'];

export const loadAllowedEndpoints = (): string[] => ALLOWED_ENDPOINTS;

export const checkEndpointHealth = async (endpoint: string): Promise<boolean> => {
  try {
    const url = `https://${endpoint}`;
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 5000);

    const res = await fetch(url, { signal: controller.signal });
    clearTimeout(timeoutId);

    if (endpoint.includes('amazonaws.com')) {
      const text = await res.text();
      return text.includes('healthy');
    }

    return res.status === 200;
  } catch {
    return false;
  }
};
