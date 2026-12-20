<?php

namespace Tests\Unit;

use Dotenv\Dotenv;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

/**
 * `cp .env.example .env` is the first step of every setup; a template Laravel cannot parse
 * ("The environment file is invalid!") stops the app from booting at all.
 */
class EnvTemplateTest extends TestCase
{
    /** @return array<string, array{string}> */
    public static function templates(): array
    {
        $found = [];
        foreach (glob(dirname(__DIR__, 2).'/.env*.example') ?: [] as $file) {
            $found[basename($file)] = [$file];
        }

        return $found;
    }

    #[DataProvider('templates')]
    public function test_template_parses_as_a_dotenv_file(string $file): void
    {
        $this->assertNotEmpty(Dotenv::parse((string) file_get_contents($file)));
    }

    public function test_main_template_ships_no_application_key_and_has_the_essentials(): void
    {
        $entries = Dotenv::parse((string) file_get_contents(dirname(__DIR__, 2).'/.env.example'));

        $this->assertSame('', (string) ($entries['APP_KEY'] ?? ''), 'APP_KEY must be generated, never shipped');
        foreach (['APP_NAME', 'APP_ENV', 'APP_DEBUG', 'DB_CONNECTION'] as $key) {
            $this->assertArrayHasKey($key, $entries);
        }
    }
}
