# ═══════════════════════════════════════════════════════════════════════════════
# 🔐 Password-based file encryption (PBKDF2-SHA256 + AES-256-CBC + HMAC-SHA256)
# ═══════════════════════════════════════════════════════════════════════════════
# v2 format (.n13enc): "N13ENC2" | salt(32) | iv(16) | ciphertext | HMAC-SHA256(32)
#   KEK = PBKDF2-SHA256(password, salt, 150000, 64) -> encKey(32) + macKey(32)
#   HMAC is computed over every byte before the MAC (encrypt-then-MAC).
# Legacy v1 files (salt(32) | iv(16) | ciphertext, no MAC) remain decryptable.
# ═══════════════════════════════════════════════════════════════════════════════

try { Add-Type -AssemblyName System.Security -ErrorAction Stop } catch { }

$script:N13EncMagic = [System.Text.Encoding]::ASCII.GetBytes('N13ENC2')
$script:N13EncIterations = 150000

function New-N13RandomBytes {
    param([int]$Count)
    $bytes = New-Object byte[] $Count
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return $bytes
}

function Test-N13BytesEqualConstantTime {
    param([byte[]]$A, [byte[]]$B)
    if ($null -eq $A -or $null -eq $B -or $A.Length -ne $B.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $A.Length; $i++) { $diff = $diff -bor ($A[$i] -bxor $B[$i]) }
    return ($diff -eq 0)
}

function Clear-N13ByteArray {
    param([byte[]]$Bytes)
    if ($Bytes -and $Bytes.Length -gt 0) { [Array]::Clear($Bytes, 0, $Bytes.Length) }
}

function ConvertTo-N13EncryptedBytes {
    <# Encrypts a byte array using the v2 authenticated format. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', '', Justification = 'Internal byte helper called after public enc/dec read the password with Read-Host -AsSecureString; PBKDF2 requires the derived password material here.')]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$PlainBytes,
        [Parameter(Mandatory)][string]$Password
    )
    $salt = New-N13RandomBytes -Count 32
    $iv = New-N13RandomBytes -Count 16
    $derive = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, $script:N13EncIterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $aes = [System.Security.Cryptography.Aes]::Create()
    $hmac = New-Object System.Security.Cryptography.HMACSHA256
    $keyMaterial = $null; $encKey = $null; $macKey = $null
    try {
        $keyMaterial = $derive.GetBytes(64)
        $encKey = New-Object byte[] 32
        $macKey = New-Object byte[] 32
        [Array]::Copy($keyMaterial, 0, $encKey, 0, 32)
        [Array]::Copy($keyMaterial, 32, $macKey, 0, 32)

        $aes.Key = $encKey
        $aes.IV = $iv
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $enc = $aes.CreateEncryptor()
        try { $cipher = $enc.TransformFinalBlock($PlainBytes, 0, $PlainBytes.Length) } finally { $enc.Dispose() }

        $ms = New-Object System.IO.MemoryStream
        try {
            $ms.Write($script:N13EncMagic, 0, $script:N13EncMagic.Length)
            $ms.Write($salt, 0, $salt.Length)
            $ms.Write($iv, 0, $iv.Length)
            $ms.Write($cipher, 0, $cipher.Length)
            $body = $ms.ToArray()
        }
        finally { $ms.Dispose() }

        $hmac.Key = $macKey
        $mac = $hmac.ComputeHash($body)
        $out = New-Object byte[] ($body.Length + $mac.Length)
        [Array]::Copy($body, 0, $out, 0, $body.Length)
        [Array]::Copy($mac, 0, $out, $body.Length, $mac.Length)
        return $out
    }
    finally {
        Clear-N13ByteArray $keyMaterial
        Clear-N13ByteArray $encKey
        Clear-N13ByteArray $macKey
        $aes.Dispose(); $hmac.Dispose(); $derive.Dispose()
    }
}

function ConvertFrom-N13EncryptedBytes {
    <# Decrypts v2 (authenticated) or legacy v1 encrypted bytes. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', '', Justification = 'Internal byte helper called after public enc/dec read the password with Read-Host -AsSecureString; PBKDF2 requires the derived password material here.')]
    param(
        [Parameter(Mandatory)][byte[]]$Data,
        [Parameter(Mandatory)][string]$Password
    )
    $magicLen = $script:N13EncMagic.Length
    $isV2 = $false
    if ($Data.Length -ge $magicLen) {
        $isV2 = $true
        for ($i = 0; $i -lt $magicLen; $i++) {
            if ($Data[$i] -ne $script:N13EncMagic[$i]) { $isV2 = $false; break }
        }
        if (-not $isV2) {
            # Reject corrupted/unknown versions of the v2 header explicitly instead of
            # silently falling back to the unauthenticated legacy format.
            $prefix = [System.Text.Encoding]::ASCII.GetBytes('N13ENC')
            $hasPrefix = $true
            for ($i = 0; $i -lt $prefix.Length; $i++) {
                if ($Data[$i] -ne $prefix[$i]) { $hasPrefix = $false; break }
            }
            if ($hasPrefix) { throw 'Unsupported or corrupted encrypted file version header.' }
        }
    }

    if ($isV2) {
        # 7 magic + 32 salt + 16 iv + >=16 ciphertext + 32 HMAC
        if ($Data.Length -lt ($magicLen + 32 + 16 + 16 + 32)) { throw 'Encrypted file is truncated or corrupt.' }
        $salt = New-Object byte[] 32
        $iv = New-Object byte[] 16
        [Array]::Copy($Data, $magicLen, $salt, 0, 32)
        [Array]::Copy($Data, $magicLen + 32, $iv, 0, 16)
        $cipherLen = $Data.Length - $magicLen - 32 - 16 - 32
        $cipher = New-Object byte[] $cipherLen
        [Array]::Copy($Data, $magicLen + 48, $cipher, 0, $cipherLen)
        $mac = New-Object byte[] 32
        [Array]::Copy($Data, $Data.Length - 32, $mac, 0, 32)

        $derive = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, $script:N13EncIterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
        $aes = [System.Security.Cryptography.Aes]::Create()
        $hmac = New-Object System.Security.Cryptography.HMACSHA256
        $keyMaterial = $null; $encKey = $null; $macKey = $null
        try {
            $keyMaterial = $derive.GetBytes(64)
            $encKey = New-Object byte[] 32
            $macKey = New-Object byte[] 32
            [Array]::Copy($keyMaterial, 0, $encKey, 0, 32)
            [Array]::Copy($keyMaterial, 32, $macKey, 0, 32)

            $bodyLen = $Data.Length - 32
            $body = New-Object byte[] $bodyLen
            [Array]::Copy($Data, 0, $body, 0, $bodyLen)
            $hmac.Key = $macKey
            $expected = $hmac.ComputeHash($body)
            if (-not (Test-N13BytesEqualConstantTime -A $expected -B $mac)) {
                throw 'Authentication failed: wrong password or the file has been modified.'
            }

            $aes.Key = $encKey
            $aes.IV = $iv
            $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
            $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
            $dec = $aes.CreateDecryptor()
            try { return $dec.TransformFinalBlock($cipher, 0, $cipher.Length) } finally { $dec.Dispose() }
        }
        finally {
            Clear-N13ByteArray $keyMaterial
            Clear-N13ByteArray $encKey
            Clear-N13ByteArray $macKey
            $aes.Dispose(); $hmac.Dispose(); $derive.Dispose()
        }
    }

    # Legacy v1: salt(32) | iv(16) | ciphertext
    if ($Data.Length -lt 64) { throw 'Encrypted file is truncated or not a valid .n13enc file.' }
    $salt = New-Object byte[] 32
    $iv = New-Object byte[] 16
    [Array]::Copy($Data, 0, $salt, 0, 32)
    [Array]::Copy($Data, 32, $iv, 0, 16)
    $cipherLen = $Data.Length - 48
    $cipher = New-Object byte[] $cipherLen
    [Array]::Copy($Data, 48, $cipher, 0, $cipherLen)
    $derive = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, 100000, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.Key = $derive.GetBytes(32)
        $aes.IV = $iv
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $dec = $aes.CreateDecryptor()
        try { return $dec.TransformFinalBlock($cipher, 0, $cipher.Length) } finally { $dec.Dispose() }
    }
    finally {
        $aes.Dispose(); $derive.Dispose()
    }
}

function Read-N13EncryptionPassword {
    param([Parameter(Mandatory)][string]$Prompt)
    $secure = Read-Host $Prompt -AsSecureString
    if (-not $secure -or $secure.Length -eq 0) { return $null }
    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr); $secure.Dispose() }
}

# ========== رمزنگاری ==========
function enc {
    <#
    .SYNOPSIS
        Encrypt files with a password (AES-256-CBC + HMAC-SHA256, v2 format).
    .EXAMPLE
        enc secret.txt
        enc *.pdf -Recurse -DeleteOriginal
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory, Position=0)]
        [string]$Path,
        [switch]$Recurse,
        [switch]$DeleteOriginal,
        [string]$OutDir
    )

    $plain = Read-N13EncryptionPassword -Prompt 'Encryption password'
    if (-not $plain) { Write-Host "✗ Password cannot be empty." -ForegroundColor Red; return }

    try {
        $items = @(Get-Item -Path $Path -ErrorAction SilentlyContinue)
        if ($items.Count -eq 0) { Write-Host "✗ No items found: $Path" -ForegroundColor Red; return }
        $files = if ($Recurse -and $items[0].PSIsContainer) {
            @(Get-ChildItem -LiteralPath $items[0].FullName -Recurse -File -ErrorAction SilentlyContinue)
        } elseif ($items[0].PSIsContainer) {
            @(Get-ChildItem -LiteralPath $items[0].FullName -File -ErrorAction SilentlyContinue)
        } else { $items }

        if ($files.Count -eq 0) { Write-Host "✗ No files to encrypt." -ForegroundColor Yellow; return }
        if (-not $OutDir) { $OutDir = (Split-Path -Parent $files[0].FullName) }
        else { $null = [System.IO.Directory]::CreateDirectory($OutDir) }

        $count = 0
        foreach ($f in $files) {
            $out = Join-Path $OutDir "$($f.Name).n13enc"
            if (-not $PSCmdlet.ShouldProcess($out, "Encrypt file $($f.FullName)")) { continue }
            try {
                $plainBytes = [System.IO.File]::ReadAllBytes($f.FullName)
                $final = ConvertTo-N13EncryptedBytes -PlainBytes $plainBytes -Password $plain
                [System.IO.File]::WriteAllBytes($out, $final)
                $count++
                Write-Host "🔒 $($f.Name) → $(Split-Path -Leaf $out)" -ForegroundColor Green
                if ($DeleteOriginal) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop }
            } catch {
                Write-Host "✗ $($f.Name) : $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        Write-Host "✅ Encrypted $count file(s). Remember your password!" -ForegroundColor Cyan
    }
    finally { $plain = $null }
}

# ========== رمزگشایی ==========
function dec {
    <#
    .SYNOPSIS
        Decrypt .n13enc files (v2 authenticated format or legacy v1 files).
    .EXAMPLE
        dec secret.txt.n13enc
        dec *.n13enc -DeleteEncrypted
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory, Position=0)]
        [string]$Path,
        [switch]$DeleteEncrypted,
        [string]$OutDir
    )

    $plain = Read-N13EncryptionPassword -Prompt 'Decryption password'
    if (-not $plain) { Write-Host "✗ Password cannot be empty." -ForegroundColor Red; return }

    try {
        $files = @(Get-Item -Path $Path -ErrorAction SilentlyContinue)
        if ($files.Count -eq 0) { Write-Host "✗ No files found: $Path" -ForegroundColor Red; return }
        if (-not $OutDir) { $OutDir = (Split-Path -Parent $files[0].FullName) }
        else { $null = [System.IO.Directory]::CreateDirectory($OutDir) }

        $ok = 0; $fail = 0
        foreach ($f in $files) {
            try {
                $data = [System.IO.File]::ReadAllBytes($f.FullName)
                $plainBytes = ConvertFrom-N13EncryptedBytes -Data $data -Password $plain
                $origName = $f.Name -replace '\.n13enc$', ''
                $outPath = Join-Path $OutDir $origName
                if (-not $PSCmdlet.ShouldProcess($outPath, "Decrypt file $($f.FullName)")) { continue }
                [System.IO.File]::WriteAllBytes($outPath, $plainBytes)
                Write-Host "🔓 $($f.Name) → $origName" -ForegroundColor Green
                $ok++
                if ($DeleteEncrypted) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop }
            } catch {
                Write-Host "✗ $($f.Name) – $($_.Exception.Message)" -ForegroundColor Red
                $fail++
            }
        }
        Write-Host "Done: $ok decrypted, $fail failed." -ForegroundColor Cyan
    }
    finally { $plain = $null }
}

# ========== ساخت کلید ==========
function keygen {
    <#
    .SYNOPSIS
        Generate a random AES-256 key/IV and copy them to the clipboard.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$OutputPath, [switch]$NoClipboard)

    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.KeySize = 256
        $aes.GenerateKey()
        $aes.GenerateIV()
        $keyData = @{
            Key = [Convert]::ToBase64String($aes.Key)
            IV  = [Convert]::ToBase64String($aes.IV)
        }
    }
    finally { $aes.Dispose() }

    if (-not $NoClipboard) {
        $clip = "Key: $($keyData.Key)`nIV:  $($keyData.IV)"
        Set-Clipboard -Value $clip
        Write-Host "🔑 Key & IV copied to clipboard." -ForegroundColor Green
    }
    else {
        Write-Host "Key: $($keyData.Key)" -ForegroundColor Green
        Write-Host "IV:  $($keyData.IV)" -ForegroundColor Green
    }
    if ($OutputPath) {
        if ($PSCmdlet.ShouldProcess($OutputPath, 'Save plaintext AES key/IV JSON (restrict access to this file)')) {
            $keyData | ConvertTo-Json | Set-Content -LiteralPath $OutputPath -Force
            Write-Host "📁 Saved to $OutputPath (plaintext - protect this file!)" -ForegroundColor Yellow
        }
    }
    Write-Host "⚠ Keep this key safe!" -ForegroundColor Yellow
}
