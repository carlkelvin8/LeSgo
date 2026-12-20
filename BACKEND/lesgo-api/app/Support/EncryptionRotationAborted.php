<?php

namespace App\Support;

use RuntimeException;

/**
 * The rotation refused to run or was rolled back. The message only ever names tables and counts.
 */
final class EncryptionRotationAborted extends RuntimeException {}
