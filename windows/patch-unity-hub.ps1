param(
    [string] $Path = 'C:\Program Files\Unity Hub\resources\app.asar',
    [string] $ExecutablePath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$data = [IO.File]::ReadAllBytes($Path)
$text = [Text.Encoding]::GetEncoding(28591).GetString($data)
$changedOffsets = [Collections.Generic.List[int]]::new()

function Find-All {
    param(
        [string] $Value,
        [string] $Pattern
    )

    $matchOffsets = [Collections.Generic.List[int]]::new()
    for ($index = $Value.IndexOf($Pattern, [StringComparison]::Ordinal);
         $index -ge 0;
         $index = $Value.IndexOf($Pattern, $index + 1, [StringComparison]::Ordinal)) {
        $matchOffsets.Add($index)
    }
    return $matchOffsets.ToArray()
}

function Set-Replacement {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes an in-memory byte buffer; the archive is written once after all blocks validate.')]
    param(
        [string] $Original,
        [string] $Replacement,
        [string] $Label
    )

    if ($Replacement.Length -gt $Original.Length) {
        throw "$Label replacement is too large"
    }
    $padded = $Replacement.PadRight($Original.Length)
    $originalMatches = @(Find-All -Value $text -Pattern $Original)
    $replacementMatches = @(Find-All -Value $text -Pattern $padded)
    if ($originalMatches.Count -eq 1 -and $replacementMatches.Count -eq 0) {
        [Text.Encoding]::ASCII.GetBytes($padded).CopyTo($data, $originalMatches[0])
        $changedOffsets.Add($originalMatches[0])
        return
    }
    if ($originalMatches.Count -eq 0 -and $replacementMatches.Count -eq 1) {
        return
    }
    throw "Expected one $Label block, found $($originalMatches.Count) original and $($replacementMatches.Count) patched"
}

Set-Replacement `
    -Original "removeOnStop: false,`n`t`t`tretry: false," `
    -Replacement "removeOnStop: false,`n`t`t`tretry: true, " `
    -Label 'Hub download options'
# Hub 3.22.6 already resumes incomplete downloads and stages EXE installers
# through execFile. The old downloader and shell-installer patches no longer apply.
Set-Replacement `
    -Original 'if (elevated) {' `
    -Replacement 'if (false   ) {' `
    -Label 'Windows installer elevation'

# Electron verifies each file against the ASAR header, then verifies that header
# against a digest embedded in the executable. Keep both levels consistent.
function Get-ArchiveFile {
    param($Files)

    foreach ($property in $Files.PSObject.Properties) {
        $entry = $property.Value
        if ($null -ne $entry.PSObject.Properties['files']) {
            Get-ArchiveFile -Files $entry.files
        } elseif ($null -ne $entry.PSObject.Properties['offset']) {
            $entry
        }
    }
}

function Get-Sha256 {
    param([byte[]] $Bytes, [int] $Offset, [int] $Count)

    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($algorithm.ComputeHash($Bytes, $Offset, $Count)).Replace('-', '').ToLowerInvariant()
    } finally {
        $algorithm.Dispose()
    }
}

$headerLength = [BitConverter]::ToInt32($data, 12)
$payloadOffset = 8 + [BitConverter]::ToInt32($data, 4)
$headerText = [Text.Encoding]::UTF8.GetString($data, 16, $headerLength)
$originalHeaderHash = Get-Sha256 -Bytes $data -Offset 16 -Count $headerLength
$header = $headerText | ConvertFrom-Json
foreach ($entry in (Get-ArchiveFile -Files $header.files)) {
    $entryOffset = $payloadOffset + [int] $entry.offset
    $entrySize = [int] $entry.size
    $affected = @($changedOffsets | Where-Object { $_ -ge $entryOffset -and $_ -lt ($entryOffset + $entrySize) })
    if ($affected.Count -eq 0) { continue }
    # Both patched Hub 3.22.6 chunks fit in one integrity block. Fail closed if
    # a future archive changes that layout instead of rewriting unrelated hashes.
    if ($entry.integrity.algorithm -ne 'SHA256' -or $entrySize -gt $entry.integrity.blockSize -or
        @($entry.integrity.blocks).Count -ne 1 -or $entry.integrity.blocks[0] -ne $entry.integrity.hash) {
        throw 'Unexpected integrity layout for a patched Hub file'
    }
    $originalHash = $entry.integrity.hash
    if (@(Find-All -Value $headerText -Pattern $originalHash).Count -ne 2) {
        throw 'Patched Hub file hash is not unique in the archive header'
    }
    $replacementHash = Get-Sha256 -Bytes $data -Offset $entryOffset -Count $entrySize
    $headerText = $headerText.Replace($originalHash, $replacementHash)
}
$headerBytes = [Text.Encoding]::UTF8.GetBytes($headerText)
if ($headerBytes.Length -ne $headerLength) { throw 'ASAR header size changed' }
$headerBytes.CopyTo($data, 16)
$replacementHeaderHash = Get-Sha256 -Bytes $data -Offset 16 -Count $headerLength

if ([string]::IsNullOrWhiteSpace($ExecutablePath)) {
    $ExecutablePath = Join-Path (Split-Path (Split-Path $Path -Parent) -Parent) 'Unity Hub.exe'
}
$executable = [IO.File]::ReadAllBytes($ExecutablePath)
$executableText = [Text.Encoding]::GetEncoding(28591).GetString($executable)
$digestOffsets = @(Find-All -Value $executableText -Pattern $originalHeaderHash)
if ($digestOffsets.Count -ne 1) { throw 'Expected one embedded ASAR header digest in the Hub executable' }
[Text.Encoding]::ASCII.GetBytes($replacementHeaderHash).CopyTo($executable, $digestOffsets[0])

[IO.File]::WriteAllBytes($Path, $data)
[IO.File]::WriteAllBytes($ExecutablePath, $executable)
