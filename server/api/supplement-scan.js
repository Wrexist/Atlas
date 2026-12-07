/**
 * Vercel route for Atlas's supplement label scanner: one photo of a
 * supplement label comes back as the product, its serving and each
 * active ingredient's amount, tied to the app's supplement catalog. The
 * prompt and JSON schema live server-side in `_lib/supplement-scan.js`;
 * auth, App Attest, limits, budget and the upstream call are the shared
 * `forwardToAnthropic` path.
 *
 * The iOS app derives this URL from `MEAL_SCANNER_ENDPOINT` (same
 * deployment, `supplement-scan` in place of `meal-scan`).
 */
import { forwardToAnthropic } from './_lib/anthropic-proxy.js';
import {
  buildSupplementScanRequest,
  readSupplementScanResult,
  SUPPLEMENT_SCAN_BETAS,
} from './_lib/supplement-scan.js';

export default async function handler(req, res) {
  await forwardToAnthropic(req, res, {
    logLabel: 'supplement-scan',
    buildBody: buildSupplementScanRequest,
    readResponse: readSupplementScanResult,
    betas: SUPPLEMENT_SCAN_BETAS,
    requireJson: true,
    // One label is quick, but a dense multivitamin panel can take a while.
    timeoutMs: 40_000,
  });
}
