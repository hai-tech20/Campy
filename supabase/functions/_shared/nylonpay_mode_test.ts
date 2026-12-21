import { apiSecretMatchesMode, modeForApiKey } from "./nylonpay_mode.ts";

Deno.test("Nylon Pay mode follows the API-key prefix", () => {
  if (
    modeForApiKey("npk_test_example") !== "test" ||
    modeForApiKey("npk_live_example") !== "live" ||
    modeForApiKey("npk_unknown_example") !== null
  ) {
    throw new Error("Nylon Pay API-key mode detection is incorrect");
  }
});

Deno.test("Nylon Pay API secret must match the inferred mode", () => {
  if (
    !apiSecretMatchesMode("nps_test_example", "test") ||
    !apiSecretMatchesMode("nps_live_example", "live") ||
    apiSecretMatchesMode("nps_test_example", "live") ||
    apiSecretMatchesMode("nps_live_example", "test")
  ) {
    throw new Error("Nylon Pay API key pair mode validation is incorrect");
  }
});
