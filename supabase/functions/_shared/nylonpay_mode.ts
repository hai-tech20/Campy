export type NylonPayMode = "test" | "live";

export const modeForApiKey = (apiKey: string): NylonPayMode | null => {
  if (apiKey.startsWith("npk_test_")) return "test";
  if (apiKey.startsWith("npk_live_")) return "live";
  return null;
};

export const apiSecretMatchesMode = (
  apiSecret: string,
  mode: NylonPayMode,
) => apiSecret.startsWith(`nps_${mode}_`);
