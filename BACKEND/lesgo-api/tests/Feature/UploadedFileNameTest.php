<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/** Stored files are public and served by extension, so the extension must match the contents, not the sender's file name. */
class UploadedFileNameTest extends TestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        config([
            'filesystems.media_disk' => 's3', 'filesystems.disks.s3.key' => 'test', 'filesystems.disks.s3.secret' => 'test',
            'filesystems.disks.s3.bucket' => 'test', 'filesystems.disks.s3.url' => 'https://media.example.test',
        ]);
        Storage::fake('s3');
    }

    #[DataProvider('names')]
    public function test_the_stored_extension_follows_the_contents(string $clientName, string $stored): void
    {
        $picture = UploadedFile::fake()->image('photo.'.($stored === 'png' ? 'png' : 'jpg'));
        $file = new UploadedFile($picture->getRealPath(), $clientName, null, null, true);

        $this->actingAs(User::factory()->create(), 'sanctum')
            ->post('/api/v1/media/upload', ['file' => $file], ['Accept' => 'application/json'])
            ->assertOk();

        $files = Storage::disk('s3')->allFiles();
        $this->assertCount(1, $files);
        $this->assertSame($stored, pathinfo($files[0], PATHINFO_EXTENSION));
    }

    public static function names(): array
    {
        return [
            'a page in disguise' => ['photo.html', 'jpg'],
            'an svg in disguise' => ['photo.svg', 'png'],
            'no extension' => ['photo', 'jpg'],
            'a normal jpg' => ['photo.JPG', 'jpg'],
            'a normal jpeg keeps its name' => ['photo.jpeg', 'jpeg'],
            'a normal png' => ['photo.png', 'png'],
        ];
    }
}
