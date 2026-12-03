<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;

/**
 * Authenticated relay to the Gemini API for the in-app assistant ("Lesly").
 *
 * Why this exists: the Gemini API key must never ship in the mobile app, where anyone can
 * extract it and spend the project's quota. The app calls this endpoint with its normal
 * Sanctum token and the server adds the key.
 *
 * It is a *narrow* relay, not an open proxy. The upstream request is REBUILT from a strict
 * schema (nothing the client sends is forwarded verbatim):
 *  - fixed upstream host and an allowlisted model (no SSRF, no expensive model switch),
 *  - text conversation parts only, plus the function call/response parts the app's own tool
 *    loop needs; no inline/file data,
 *  - only custom function declarations (no built-in Google Search, code execution, URL context),
 *  - a small numeric generationConfig allowlist with hard caps, a single candidate, and a
 *    server-chosen thinking budget,
 *  - server-side safety settings (the client cannot weaken them),
 *  - request size and turn-count caps, plus per-user throttling (`assistant` rate limiter).
 */
class AssistantRelayController extends Controller
{
    private const UPSTREAM = 'https://generativelanguage.googleapis.com/v1beta/models/';

    private const MAX_BODY_BYTES = 65536;

    private const MAX_OUTPUT_TOKENS = 1024;

    private const MAX_TURNS = 40;

    private const MAX_PARTS_PER_TURN = 8;

    private const MAX_FUNCTION_DECLARATIONS = 40;

    private const ROLES = ['user', 'model', 'function'];

    public function generate(Request $request, string $model): JsonResponse
    {
        $key = (string) config('services.gemini.key');
        if ($key === '') {
            return $this->relayError('The assistant is not configured.', 503);
        }

        if (! in_array($model, (array) config('services.gemini.models', []), true)) {
            return $this->relayError('Unsupported model.', 422);
        }

        $raw = $request->getContent();
        if (strlen($raw) > self::MAX_BODY_BYTES) {
            return $this->relayError('Request too large.', 413);
        }

        $input = json_decode($raw, true);
        $payload = is_array($input) ? $this->rebuild($input, $model) : null;
        if ($payload === null) {
            return $this->relayError('Invalid request.', 422);
        }

        try {
            $response = Http::withHeaders(['x-goog-api-key' => $key])
                ->acceptJson()
                ->timeout((int) config('services.gemini.timeout', 25))
                ->post(self::UPSTREAM.$model.':generateContent', $payload);
        } catch (\Throwable $e) {
            // Never include the exception message: it can contain the request URL/headers.
            Log::warning('Assistant relay upstream failure', ['exception' => get_class($e)]);

            return $this->relayError('The assistant is temporarily unavailable.', 502);
        }

        if ($response->failed()) {
            Log::info('Assistant relay upstream non-success', ['status' => $response->status(), 'model' => $model]);
        }

        // Pass the upstream status through so the client's quota/error handling keeps working,
        // but only ever return JSON (never an upstream HTML error page).
        $body = $response->json();

        return response()->json(
            is_array($body) ? $body : ['error' => ['message' => 'Unexpected upstream response.']],
            $response->status() >= 100 ? $response->status() : 502
        );
    }

    /**
     * Build the upstream payload from validated pieces only. Returns null when the request does
     * not fit the schema.
     *
     * @param  array<string, mixed>  $in
     * @return array<string, mixed>|null
     */
    private function rebuild(array $in, string $model): ?array
    {
        $contents = $this->contents($in['contents'] ?? null);
        if ($contents === null) {
            return null;
        }

        $out = ['contents' => $contents];

        if (array_key_exists('systemInstruction', $in)) {
            // google_generative_ai sends role "system" here; the API ignores the role of a system
            // instruction, so drop it rather than loosening the conversation role allowlist.
            $systemInput = $in['systemInstruction'];
            if (is_array($systemInput)) {
                unset($systemInput['role']);
            }
            $system = $this->content($systemInput, allowFunctionParts: false, requireRole: false);
            if ($system === null) {
                return null;
            }
            $out['systemInstruction'] = $system;
        }

        if (array_key_exists('tools', $in)) {
            $tools = $this->tools($in['tools']);
            if ($tools === null) {
                return null;
            }
            if ($tools !== []) {
                $out['tools'] = $tools;
            }
        }

        if (array_key_exists('toolConfig', $in)) {
            $mode = $in['toolConfig']['functionCallingConfig']['mode'] ?? null;
            if (is_string($mode) && in_array($mode, ['AUTO', 'ANY', 'NONE'], true)) {
                $out['toolConfig'] = ['functionCallingConfig' => ['mode' => $mode]];
            }
        }

        $generation = $this->generationConfig($in['generationConfig'] ?? [], $model);
        if ($generation === null) {
            return null;
        }
        $out['generationConfig'] = $generation;

        // Client-supplied safetySettings are intentionally dropped; Gemini's defaults apply.
        return $out;
    }

    /** @return list<array<string, mixed>>|null */
    private function contents(mixed $value): ?array
    {
        if (! is_array($value) || ! array_is_list($value) || $value === [] || count($value) > self::MAX_TURNS) {
            return null;
        }

        $result = [];
        foreach ($value as $turn) {
            $clean = $this->content($turn, allowFunctionParts: true, requireRole: true);
            if ($clean === null) {
                return null;
            }
            $result[] = $clean;
        }

        return $result;
    }

    /** @return array<string, mixed>|null */
    private function content(mixed $turn, bool $allowFunctionParts, bool $requireRole): ?array
    {
        if (! is_array($turn) || ! isset($turn['parts']) || ! is_array($turn['parts']) || ! array_is_list($turn['parts'])
            || $turn['parts'] === [] || count($turn['parts']) > self::MAX_PARTS_PER_TURN) {
            return null;
        }

        $out = [];

        if (isset($turn['role'])) {
            if (! is_string($turn['role']) || ! in_array($turn['role'], self::ROLES, true)) {
                return null;
            }
            $out['role'] = $turn['role'];
        } elseif ($requireRole) {
            return null;
        }

        $parts = [];
        foreach ($turn['parts'] as $part) {
            if (! is_array($part)) {
                return null;
            }

            if (isset($part['text']) && is_string($part['text'])) {
                $parts[] = ['text' => $part['text']];
            } elseif ($allowFunctionParts && isset($part['functionCall']['name']) && is_string($part['functionCall']['name'])) {
                $parts[] = ['functionCall' => [
                    'name' => $part['functionCall']['name'],
                    'args' => is_array($part['functionCall']['args'] ?? null) ? $part['functionCall']['args'] : new \stdClass,
                ]];
            } elseif ($allowFunctionParts && isset($part['functionResponse']['name']) && is_string($part['functionResponse']['name'])) {
                $parts[] = ['functionResponse' => [
                    'name' => $part['functionResponse']['name'],
                    'response' => is_array($part['functionResponse']['response'] ?? null) ? $part['functionResponse']['response'] : new \stdClass,
                ]];
            } else {
                // inlineData, fileData, executableCode, unknown shapes... all rejected.
                return null;
            }
        }

        $out['parts'] = $parts;

        return $out;
    }

    /**
     * Only custom function declarations are allowed: built-in tools (googleSearch, codeExecution,
     * urlContext, ...) are server-side capabilities the client must not be able to switch on.
     *
     * @return list<array<string, mixed>>|null
     */
    private function tools(mixed $value): ?array
    {
        if (! is_array($value) || ! array_is_list($value)) {
            return null;
        }

        $declarations = [];
        foreach ($value as $tool) {
            if (! is_array($tool) || array_diff(array_keys($tool), ['functionDeclarations']) !== []) {
                return null;
            }
            foreach ((array) ($tool['functionDeclarations'] ?? []) as $declaration) {
                if (! is_array($declaration) || ! isset($declaration['name']) || ! is_string($declaration['name'])) {
                    return null;
                }
                $declarations[] = $declaration;
            }
        }

        if (count($declarations) > self::MAX_FUNCTION_DECLARATIONS) {
            return null;
        }

        return $declarations === [] ? [] : [['functionDeclarations' => $declarations]];
    }

    /** @return array<string, mixed>|null */
    private function generationConfig(mixed $value, string $model): ?array
    {
        if (! is_array($value)) {
            return null;
        }

        $out = [
            'candidateCount' => 1, // never pay for several candidates
            'maxOutputTokens' => self::MAX_OUTPUT_TOKENS,
        ];

        // Server-chosen: unbounded "thinking" tokens would bypass the intent of the output cap.
        // (thinkingConfig is only valid on the 2.5 model family.)
        if (str_starts_with($model, 'gemini-2.5')) {
            $out['thinkingConfig'] = ['thinkingBudget' => (int) config('services.gemini.thinking_budget', 0)];
        }

        if (isset($value['maxOutputTokens']) && is_numeric($value['maxOutputTokens'])) {
            $out['maxOutputTokens'] = max(1, min((int) $value['maxOutputTokens'], self::MAX_OUTPUT_TOKENS));
        }
        if (isset($value['temperature']) && is_numeric($value['temperature'])) {
            $out['temperature'] = max(0.0, min((float) $value['temperature'], 1.0));
        }
        if (isset($value['topP']) && is_numeric($value['topP'])) {
            $out['topP'] = max(0.0, min((float) $value['topP'], 1.0));
        }
        if (isset($value['topK']) && is_numeric($value['topK'])) {
            $out['topK'] = max(1, min((int) $value['topK'], 64));
        }
        if (isset($value['responseMimeType']) && in_array($value['responseMimeType'], ['text/plain', 'application/json'], true)) {
            $out['responseMimeType'] = $value['responseMimeType'];
        }

        return $out;
    }

    private function relayError(string $message, int $status): JsonResponse
    {
        return response()->json(['error' => ['code' => $status, 'message' => $message]], $status);
    }
}
