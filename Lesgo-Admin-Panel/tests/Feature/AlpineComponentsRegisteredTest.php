<?php

namespace Tests\Feature;

use Illuminate\Support\Facades\File;
use Tests\TestCase;

/**
 * A page whose x-data names a component nobody defines renders, but its
 * script fails in the browser. The two-factor QR code disappeared that way.
 */
class AlpineComponentsRegisteredTest extends TestCase
{
    public function test_every_alpine_component_used_in_a_view_is_defined(): void
    {
        $views = collect(File::allFiles(resource_path('views')))->map->getContents()->implode("\n");
        $scripts = collect(File::allFiles(resource_path('js')))->map->getContents()->implode("\n")."\n".$views;

        preg_match_all('/x-data="([A-Za-z_]\w*)\(/', $views, $used);
        $this->assertNotEmpty($used[1]);

        $missing = collect($used[1])->unique()->reject(fn (string $name) => preg_match(
            '/Alpine\.data\([\'"]'.$name.'[\'"]|function\s+'.$name.'\s*\(|window\.'.$name.'\s*=/',
            $scripts
        ))->values()->all();

        $this->assertSame([], $missing, 'Alpine components used in views but never defined');
    }
}
