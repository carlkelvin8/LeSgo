<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Client\Request as HttpRequest;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

class AssistantRelayTest extends TestCase
{
    use RefreshDatabase;

    private const URL = '/api/v1/assistant/gemini/gemini-2.5-flash';

    private function body(array $extra = []): array
    {
        return array_merge([
            'contents' => [['role' => 'user', 'parts' => [['text' => 'Where is my order?']]]],
        ], $extra);
    }

    private function asCustomer(): static
    {
        return $this->actingAs(User::factory()->create(['role' => 'customer']), 'sanctum');
    }

    public function test_requires_authentication(): void
    {
        Http::fake();

        $this->postJson(self::URL, $this->body())->assertUnauthorized();

        Http::assertNothingSent();
    }

    public function test_relays_with_the_server_key_and_returns_the_upstream_body(): void
    {
        config(['services.gemini.key' => 'server-side-secret']);
        Http::fake(['generativelanguage.googleapis.com/*' => Http::response(
            ['candidates' => [['content' => ['parts' => [['text' => 'Hi from Gemini']]]]]], 200
        )]);

        $response = $this->asCustomer()->postJson(self::URL, $this->body());

        $response->assertOk()->assertJsonPath('candidates.0.content.parts.0.text', 'Hi from Gemini');

        Http::assertSent(function (HttpRequest $request) {
            return str_starts_with($request->url(), 'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent')
                && $request->header('x-goog-api-key') === ['server-side-secret'];
        });

        // The secret must never be echoed back to the client.
        $this->assertStringNotContainsString('server-side-secret', $response->getContent());
    }

    public function test_unconfigured_key_returns_503_so_the_app_falls_back_to_local_answers(): void
    {
        config(['services.gemini.key' => null]);
        Http::fake();

        $this->asCustomer()->postJson(self::URL, $this->body())->assertStatus(503);

        Http::assertNothingSent();
    }

    public function test_model_must_be_on_the_allowlist_and_cannot_redirect_the_upstream_host(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake();

        $this->asCustomer()->postJson('/api/v1/assistant/gemini/some-other-model', $this->body())->assertStatus(422);
        $this->asCustomer()->postJson('/api/v1/assistant/gemini/evil.com', $this->body())->assertStatus(422);

        Http::assertNothingSent();
    }

    public function test_payload_is_rebuilt_from_a_strict_schema(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake(['*' => Http::response(['candidates' => []], 200)]);

        $this->asCustomer()->postJson(self::URL, $this->body([
            'generationConfig' => [
                'maxOutputTokens' => 100000, 'temperature' => 0.3, 'candidateCount' => 8,
                'thinkingConfig' => ['thinkingBudget' => 24576], 'responseSchema' => ['x' => 1],
            ],
            'safetySettings' => [['category' => 'HARM_CATEGORY_HARASSMENT', 'threshold' => 'BLOCK_NONE']],
            'cachedContent' => 'attacker-controlled',
            'someUnknownField' => true,
        ]))->assertOk();

        Http::assertSent(function (HttpRequest $request) {
            $data = $request->data();
            $g = $data['generationConfig'];

            return ! array_key_exists('cachedContent', $data)
                && ! array_key_exists('someUnknownField', $data)
                && ! array_key_exists('safetySettings', $data)          // client cannot weaken safety
                && $g['maxOutputTokens'] === 1024                       // capped
                && $g['candidateCount'] === 1                           // forced
                && $g['temperature'] === 0.3
                && $g['thinkingConfig'] === ['thinkingBudget' => 0]     // server-chosen, not 24576
                && ! array_key_exists('responseSchema', $g);
        });
    }

    public function test_thinking_config_is_only_sent_to_models_that_support_it(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake(['*' => Http::response(['candidates' => []], 200)]);

        $this->asCustomer()->postJson('/api/v1/assistant/gemini/gemini-2.0-flash', $this->body())->assertOk();

        Http::assertSent(fn (HttpRequest $r) => ! array_key_exists('thinkingConfig', $r->data()['generationConfig']));
    }

    public function test_function_declarations_and_the_tool_loop_still_work(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake(['*' => Http::response(['candidates' => []], 200)]);

        $this->asCustomer()->postJson(self::URL, [
            'systemInstruction' => ['parts' => [['text' => 'You are Lesly.']]],
            'contents' => [
                ['role' => 'user', 'parts' => [['text' => 'track my order']]],
                ['role' => 'model', 'parts' => [['functionCall' => ['name' => 'get_order', 'args' => ['id' => 5]]]]],
                ['role' => 'function', 'parts' => [['functionResponse' => ['name' => 'get_order', 'response' => ['status' => 'accepted']]]]],
            ],
            'tools' => [['functionDeclarations' => [['name' => 'get_order', 'description' => 'x', 'parameters' => ['type' => 'OBJECT']]]]],
            'toolConfig' => ['functionCallingConfig' => ['mode' => 'AUTO']],
        ])->assertOk();

        Http::assertSent(function (HttpRequest $r) {
            $d = $r->data();

            return $d['tools'][0]['functionDeclarations'][0]['name'] === 'get_order'
                && $d['toolConfig']['functionCallingConfig']['mode'] === 'AUTO'
                && $d['contents'][1]['parts'][0]['functionCall']['name'] === 'get_order'
                && $d['contents'][2]['parts'][0]['functionResponse']['response']['status'] === 'accepted';
        });
    }

    public function test_the_exact_request_shape_produced_by_the_flutter_client_is_accepted(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake(['*' => Http::response(['candidates' => []], 200)]);

        // google_generative_ai serializes Content.system(...) with role "system".
        $this->asCustomer()->postJson(self::URL, [
            'systemInstruction' => ['role' => 'system', 'parts' => [['text' => 'You are Lesly.']]],
            'contents' => [['role' => 'user', 'parts' => [['text' => 'hi']]]],
            'generationConfig' => ['temperature' => 0.3, 'maxOutputTokens' => 512],
        ])->assertOk();

        Http::assertSent(fn (HttpRequest $r) => ! array_key_exists('role', $r->data()['systemInstruction'])
            && $r->data()['systemInstruction']['parts'][0]['text'] === 'You are Lesly.');
    }

    public function test_server_side_capabilities_and_binary_parts_are_rejected(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake();

        $cases = [
            'built-in search' => $this->body(['tools' => [['googleSearch' => new \stdClass]]]),
            'code execution' => $this->body(['tools' => [['codeExecution' => new \stdClass]]]),
            'inline data' => ['contents' => [['role' => 'user', 'parts' => [['inlineData' => ['mimeType' => 'image/png', 'data' => 'AAAA']]]]]],
            'file data' => ['contents' => [['role' => 'user', 'parts' => [['fileData' => ['fileUri' => 'https://x/y']]]]]],
            'bad role' => ['contents' => [['role' => 'system', 'parts' => [['text' => 'x']]]]],
            'bad generationConfig' => $this->body(['generationConfig' => 'not-an-object']),
        ];

        foreach ($cases as $label => $bad) {
            $this->asCustomer()->postJson(self::URL, $bad)->assertStatus(422, "{$label} must be rejected");
        }

        Http::assertNothingSent();
    }

    public function test_oversized_and_malformed_requests_are_rejected_before_any_upstream_call(): void
    {
        config(['services.gemini.key' => 'k']);
        Http::fake();

        $big = $this->body(['contents' => [['role' => 'user', 'parts' => [['text' => str_repeat('a', 70000)]]]]]);
        $this->asCustomer()->postJson(self::URL, $big)->assertStatus(413);
        $this->asCustomer()->postJson(self::URL, ['nope' => 1])->assertStatus(422);

        Http::assertNothingSent();
    }

    public function test_upstream_quota_errors_pass_through_and_network_failures_are_generic(): void
    {
        config(['services.gemini.key' => 'k']);

        Http::fake(['*' => Http::response(['error' => ['code' => 429, 'message' => 'quota exceeded']], 429)]);
        $this->asCustomer()->postJson(self::URL, $this->body())->assertStatus(429);

        Http::fake(['*' => fn () => throw new \Illuminate\Http\Client\ConnectionException('cURL error: https://x?key=SECRET')]);
        $response = $this->asCustomer()->postJson(self::URL, $this->body());
        $response->assertStatus(502);
        $this->assertStringNotContainsString('SECRET', $response->getContent());
    }
}
