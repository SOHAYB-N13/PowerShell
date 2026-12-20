#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\crypto.ps1')

function Test-N13CryptoThrows {
    param([scriptblock]$Script)
    try { & $Script | Out-Null; return $false } catch { return $true }
}

Describe 'N13 authenticated encryption (v2)' {
    It 'round-trips UTF-8 text including Persian characters' {
        $text = 'Hello / سلام دنیا / 12345'
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
        $enc = ConvertTo-N13EncryptedBytes -PlainBytes $bytes -Password 'correct horse battery staple'
        $dec = ConvertFrom-N13EncryptedBytes -Data $enc -Password 'correct horse battery staple'
        [System.Text.Encoding]::UTF8.GetString($dec) | Should Be $text
    }

    It 'round-trips empty data' {
        $enc = ConvertTo-N13EncryptedBytes -PlainBytes ([byte[]]@()) -Password 'pw'
        $dec = ConvertFrom-N13EncryptedBytes -Data $enc -Password 'pw'
        $dec.Length | Should Be 0
    }

    It 'detects a tampered ciphertext byte' {
        $enc = ConvertTo-N13EncryptedBytes -PlainBytes ([System.Text.Encoding]::UTF8.GetBytes('secret')) -Password 'pw'
        $tampered = [byte[]]$enc.Clone()
        $tampered[$tampered.Length - 40] = $tampered[$tampered.Length - 40] -bxor 1
        (Test-N13CryptoThrows { ConvertFrom-N13EncryptedBytes -Data $tampered -Password 'pw' }) | Should Be $true
    }

    It 'rejects the wrong password with an authentication error' {
        $enc = ConvertTo-N13EncryptedBytes -PlainBytes ([System.Text.Encoding]::UTF8.GetBytes('secret')) -Password 'pw'
        (Test-N13CryptoThrows { ConvertFrom-N13EncryptedBytes -Data $enc -Password 'wrong' }) | Should Be $true
    }

    It 'still decrypts legacy v1 files (no MAC)' {
        $salt = New-N13RandomBytes -Count 32
        $iv = New-N13RandomBytes -Count 16
        $derive = New-Object System.Security.Cryptography.Rfc2898DeriveBytes('legacy-pw', $salt, 100000, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
        $aes = [System.Security.Cryptography.Aes]::Create()
        try {
            $aes.Key = $derive.GetBytes(32)
            $aes.IV = $iv
            $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
            $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
            $encryptor = $aes.CreateEncryptor()
            $plain = [System.Text.Encoding]::UTF8.GetBytes('legacy payload')
            $cipher = $encryptor.TransformFinalBlock($plain, 0, $plain.Length)
            $encryptor.Dispose()
        }
        finally { $aes.Dispose(); $derive.Dispose() }
        $legacy = New-Object byte[] ($salt.Length + $iv.Length + $cipher.Length)
        [Array]::Copy($salt, 0, $legacy, 0, 32)
        [Array]::Copy($iv, 0, $legacy, 32, 16)
        [Array]::Copy($cipher, 0, $legacy, 48, $cipher.Length)
        $dec = ConvertFrom-N13EncryptedBytes -Data $legacy -Password 'legacy-pw'
        [System.Text.Encoding]::UTF8.GetString($dec) | Should Be 'legacy payload'
    }

    It 'rejects truncated data with a clear error instead of index errors' {
        (Test-N13CryptoThrows { ConvertFrom-N13EncryptedBytes -Data ([byte[]](1, 2, 3)) -Password 'pw' }) | Should Be $true
    }
}
