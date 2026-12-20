# GPU shader caches - regenerated automatically by drivers/games.
Register-N13Cleaner @{
    Id              = 'ShaderCache'
    DisplayName     = 'Shader caches'
    Description     = 'DirectX, NVIDIA, AMD, Intel and Steam shader caches.'
    Mode            = 'Quick'
    Risk            = 'Safe'
    RequiresAdmin   = $false
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $true
    Targets         = @(
        @{ Path = '%LOCALAPPDATA%\D3DSCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\NVIDIA\DXCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\NVIDIA\GLCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\NVIDIA\ComputeCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\AMD\DxCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\AMD\GLCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\AMD\VkCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\Intel\ShaderCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\Microsoft\DirectX\ShaderCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\Microsoft\DirectX\UserGpuCache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = 'C:\Program Files (x86)\Steam\steamapps\shadercache'; Recurse = $true; MaxDepth = 16; RequiresAdmin = $true }
    )
    Notes           = 'Shader caches rebuild on demand. Locked caches are skipped while a game is running.'
}
