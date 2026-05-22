<#
.SYNOPSIS
    Install, upgrade, or uninstall ClaudeToken on Windows.

.DESCRIPTION
    Downloads and installs ClaudeToken TUI.

    Quick install:

        irm https://github.com/SEU_USUARIO/claude-token-tui/releases/latest/download/install.ps1 | iex

    Specific version:

        $env:CLAUDETOKEN_VERSION="1.0.0"; irm https://github.com/SEU_USUARIO/claude-token-tui/releases/latest/download/install.ps1 | iex

    Custom install directory:

        $env:CLAUDETOKEN_INSTALL_DIR="D:\ClaudeToken"; irm https://github.com/SEU_USUARIO/claude-token-tui/releases/latest/download/install.ps1 | iex

    Uninstall:

        $env:CLAUDETOKEN_UNINSTALL=1; irm https://github.com/SEU_USUARIO/claude-token-tui/releases/latest/download/install.ps1 | iex

    Environment variables:

        CLAUDETOKEN_VERSION       Target version (default: latest)
        CLAUDETOKEN_INSTALL_DIR  Custom install directory
        CLAUDETOKEN_UNINSTALL    Set to 1 to uninstall
        CLAUDETOKEN_DEBUG        Enable verbose output

.EXAMPLE
    irm https://github.com/SEU_USUARIO/claude-token-tui/releases/latest/download/install.ps1 | iex

.LINK
    https://github.com/SEU_USUARIO/claude-token-tui
#>

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# --------------------------------------------------------------------------
# Configuration from environment variables
# --------------------------------------------------------------------------

$Version      = if ($env:CLAUDETOKEN_VERSION) { $env:CLAUDETOKEN_VERSION } else { "" }
$InstallDir   = if ($env:CLAUDETOKEN_INSTALL_DIR) { $env:CLAUDETOKEN_INSTALL_DIR } else { "" }
$Uninstall    = $env:CLAUDETOKEN_UNINSTALL -eq "1"
$DebugInstall = [bool]$env:CLAUDETOKEN_DEBUG

# --------------------------------------------------------------------------
# Constants
# --------------------------------------------------------------------------

$AppName = "ClaudeToken"
$GitHubRepo = "SEU_USUARIO/claude-token-tui"  # TODO: Change to your GitHub repo

# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

function Write-Status {
    param([string]$Message)
    if ($DebugInstall) { Write-Host $Message }
}

function Write-Step {
    param([string]$Message)
    if ($DebugInstall) { Write-Host ">>> $Message" -ForegroundColor Cyan }
}

function Test-Java {
    try {
        $version = & java -version 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Status "  Java found: $version"
            return $true
        }
    } catch {}
    return $false
}

function Install-Java {
    Write-Step "Installing Java 11 (OpenJDK)..."

    $jdkUrl = "https://github.com/adoptium/temurin11-binaries/releases/download/jdk-11.0.21%2B9/OpenJDK11U-jdk_x64_windows_hotspot_11.0.21_9.zip"
    $jdkZip = "$env:TEMP\jdk11.zip"

    Write-Status "  Downloading: $jdkUrl"
    Invoke-WebRequest -Uri $jdkUrl -OutFile $jdkZip -UseBasicParsing

    $javaDir = Join-Path $InstallDir "java"
    if (Test-Path $javaDir) {
        Remove-Item -Path $javaDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $javaDir -Force | Out-Null

    Write-Status "  Extracting to: $javaDir"
    Expand-Archive -Path $jdkZip -DestinationPath $javaDir -Force

    $javaHome = (Get-ChildItem $javaDir -Directory | Where-Object { $_.Name -match "jdk" } | Select-Object -First 1).FullName
    $env:JAVA_HOME = $javaHome
    $env:PATH = "$javaHome\bin;$env:PATH"

    Remove-Item $jdkZip -Force -ErrorAction SilentlyContinue
    Write-Status "  Java installed to: $javaHome"
}

function Update-SessionPath {
    # Update PATH in current session so 'claudetoken' works immediately
    if ($InstallDir) {
        $appDir = $InstallDir
    } else {
        $appDir = Join-Path $env:LOCALAPPDATA $AppName
    }

    # Add to PATH if not already present
    if (Test-Path $appDir) {
        $currentPath = $env:PATH -split ';'
        if ($appDir -notin $currentPath) {
            $env:PATH = "$appDir;$env:PATH"
            Write-Status "  Added $appDir to session PATH"
        }
    }
}

function Invoke-Download {
    param(
        [string]$Url,
        [string]$OutFile
    )

    Write-Status "  Downloading: $Url"
    try {
        $request = [System.Net.HttpWebRequest]::Create($Url)
        $request.AllowAutoRedirect = $true
        $response = $request.GetResponse()
        $totalBytes = $response.ContentLength
        $stream = $response.GetResponseStream()
        $fileStream = [System.IO.FileStream]::new($OutFile, [System.IO.FileMode]::Create)
        $buffer = [byte[]]::new(65536)
        $totalRead = 0
        $lastUpdate = [DateTime]::MinValue
        $barWidth = 40

        try {
            while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $fileStream.Write($buffer, 0, $read)
                $totalRead += $read

                $now = [DateTime]::UtcNow
                if (($now - $lastUpdate).TotalMilliseconds -ge 250) {
                    if ($totalBytes -gt 0) {
                        $pct = [math]::Min(100.0, ($totalRead / $totalBytes) * 100)
                        $filled = [math]::Floor($barWidth * $pct / 100)
                        $empty = $barWidth - $filled
                        $bar = ('#' * $filled) + (' ' * $empty)
                        $pctFmt = $pct.ToString("0.0")
                        Write-Host -NoNewline "`r$bar ${pctFmt}%"
                    } else {
                        $sizeMB = [math]::Round($totalRead / 1MB, 1)
                        Write-Host -NoNewline "`r${sizeMB} MB downloaded..."
                    }
                    $lastUpdate = $now
                }
            }

            # Final progress update
            if ($totalBytes -gt 0) {
                $bar = '#' * $barWidth
                Write-Host "`r$bar 100.0%"
            } else {
                $sizeMB = [math]::Round($totalRead / 1MB, 1)
                Write-Host "`r${sizeMB} MB downloaded.          "
            }
        } finally {
            $fileStream.Close()
            $stream.Close()
            $response.Close()
        }
    } catch {
        if ($_.Exception -is [System.Net.WebException]) {
            $webEx = [System.Net.WebException]$_.Exception
            if ($webEx.Response -and ([System.Net.HttpWebResponse]$webEx.Response).StatusCode -eq [System.Net.HttpStatusCode]::NotFound) {
                throw "Download failed: not found at $Url"
            }
        }
        if ($_.Exception.InnerException -is [System.Net.WebException]) {
            $webEx = [System.Net.WebException]$_.Exception.InnerException
            if ($webEx.Response -and ([System.Net.HttpWebResponse]$webEx.Response).StatusCode -eq [System.Net.HttpStatusCode]::NotFound) {
                throw "Download failed: not found at $Url"
            }
        }
        throw "Download failed for ${Url}: $($_.Exception.Message)"
    }
}

# --------------------------------------------------------------------------
# Uninstall
# --------------------------------------------------------------------------

function Invoke-Uninstall {
    Write-Step "Uninstalling $AppName"

    if ($InstallDir) {
        $targetDir = $InstallDir
    } else {
        $targetDir = Join-Path $env:LOCALAPPDATA $AppName
    }

    if (-not (Test-Path $targetDir)) {
        Write-Host ">>> $AppName is not installed."
        return
    }

    # Remove from PATH
    $userPath = [Environment]::GetEnvironmentVariable("PATH", "User")
    if ($userPath -like "*$targetDir*") {
        $newPath = ($userPath -split ';' | Where-Object { $_ -ne $targetDir }) -join ';'
        [Environment]::SetEnvironmentVariable("PATH", $newPath, "User")
    }

    # Remove installation directory
    Remove-Item -Path $targetDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host ">>> $AppName has been uninstalled."
}

# --------------------------------------------------------------------------
# Install
# --------------------------------------------------------------------------

function Invoke-Install {
    # Determine install directory
    if ($InstallDir) {
        $targetDir = $InstallDir
    } else {
        $targetDir = Join-Path $env:LOCALAPPDATA $AppName
    }

    # Create install directory
    if (-not (Test-Path $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }

    # Check for Java
    Write-Step "Checking for Java"
    if (-not (Test-Java)) {
        Install-Java
    }

    # Get version if not specified
    if (-not $Version) {
        Write-Status "  Fetching latest version..."
        $releases = Invoke-RestMethod "https://api.github.com/repos/$GitHubRepo/releases/latest"
        $Version = $releases.tag_name -replace "^v", ""
    }

    # Download JAR
    Write-Step "Downloading $AppName v$Version"
    if (-not $DebugInstall) {
        Write-Host ">>> Downloading $AppName for Windows..."
    }

    $jarUrl = "https://github.com/$GitHubRepo/releases/download/v$Version/claude-token-tui-$Version.jar"
    $jarPath = Join-Path $targetDir "claude-token-tui.jar"
    Invoke-Download -Url $jarUrl -OutFile $jarPath

    # Create batch file to run the app
    Write-Step "Creating launcher"

    $batchContent = "@echo off
setlocal
set \"JAVA_HOME=%~dp0java\"
if exist \"%JAVA_HOME%\bin\java.exe\" (
    set \"PATH=%JAVA_HOME%\bin;%PATH%\"
)
start \"$AppName\" /B \"java\" -jar \"%~dp0claude-token-tui.jar\" %*
"
    $batchPath = Join-Path $targetDir "claudetoken.bat"
    Set-Content -Path $batchPath -Value $batchContent -Encoding ASCII

    # Add to PATH (current user)
    Write-Step "Updating PATH"
    $userPath = [Environment]::GetEnvironmentVariable("PATH", "User")
    if ($userPath -notlike "*$targetDir*") {
        [Environment]::SetEnvironmentVariable("PATH", "$targetDir;$userPath", "User")
    }

    # Update PATH in current session
    Update-SessionPath

    Write-Host ">>> Install complete. Run 'claudetoken' from the command line."
}

# --------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------

if ($Uninstall) {
    Invoke-Uninstall
} else {
    Invoke-Install
}
# MIIflgYJKoZIhvcNAQcCoIIfhzCCH4MCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCCe3FbDUbvNhZK5
# uhNZsu2YLO52YqmtBV85AN5fIurEZ6CCGm8wggM5MIICwKADAgECAhANkmgYrd08
# R3WPCs6TebLnMAoGCCqGSM49BAMDME0xCzAJBgNVBAYTAlVTMRcwFQYDVQQKEw5E
# aWdpQ2VydCwgSW5jLjElMCMGA1UEAxMcRGlnaUNlcnQgQ1MgRUNDIFAzODQgUm9v
# dCBHNTAeFw0yMTAyMTEwMDAwMDBaFw0zNjAyMTAyMzU5NTlaMFMxCzAJBgNVBAYT
# AlVTMRcwFQYDVQQKEw5EaWdpQ2VydCwgSW5jLjErMCkGA1UEAxMiRGlnaUNlcnQg
# RzUgQ1MgRUNDIFNIQTM4NCAyMDIxIENBMTB2MBAGByqGSM49AgEGBSuBBAAiA2IA
# BL/O8ofiwsu7/PN7f/68fJ9ETk5w7vtM3DcwIwCVp3Zj+NrnQpOigZKZeF/Axels
# FOhvuGyjGm8hT3ZboOEWf2WDilwp/lQcsSLSIN0dD3DSGkUmIwAHArrSeT47CwZN
# lKOCAV0wggFZMBIGA1UdEwEB/wQIMAYBAf8CAQAwHQYDVR0OBBYEFNcdx/rG+oJ0
# IEVxNBIvVdWYQZJeMB8GA1UdIwQYMBaAFPCMmHE5OGXCOhumF2YdyO1l3pI2MA4G
# A1UdDwEB/wQEAwIBhjATBgNVHSUEDDAKBggrBgEFBQcDAzB5BggrBgEFBQcBAQRt
# MGswJAYIKwYBBQUHMAGGGGh0dHA6Ly9vY3NwLmRpZ2ljZXJ0LmNvbTBDBggrBgEF
# BQcwAoY3aHR0cDovL2NhY2VydHMuZGlnaWNlcnQuY29tL0RpZ2lDZXJ0Q1NFQ0NQ
# Mzg0Um9vdEc1LmNydDBFBgNVHR8EPjA8MDqgOKA2hjRodHRwOi8vY3JsMy5kaWdp
# Y2VydC5jb20vRGlnaUNlcnRDU0VDQ1AzODRSb290RzUuY3JsMBwGA1UdIAQVMBMw
# BwYFZ4EMAQMwCAYGZ4EMAQQBMAoGCCqGSM49BAMDA2cAMGQCMHIJaKNEKcmiBl/3
# hTkcb/lLhAUzEQ4FIDLEQJsXGCtcwpeHmpruhLYX6FPYM/PFPAIwIi2ErRf/XhvF
# m+s02I1JbN6vZMNTJHDoc0h+eQeCpoYVBUArJLkjvumu/ney0rRdMIID9DCCA3qg
# AwIBAgIQCewMazrPL8u9C7dInjiZmTAKBggqhkjOPQQDAzBTMQswCQYDVQQGEwJV
# UzEXMBUGA1UEChMORGlnaUNlcnQsIEluYy4xKzApBgNVBAMTIkRpZ2lDZXJ0IEc1
# IENTIEVDQyBTSEEzODQgMjAyMSBDQTEwHhcNMjYwMjEyMDAwMDAwWhcNMjkwMjEz
# MjM1OTU5WjCBvTETMBEGCysGAQQBgjc8AgEDEwJDQTEYMBYGCysGAQQBgjc8AgEC
# EwdPbnRhcmlvMR0wGwYDVQQPDBRQcml2YXRlIE9yZ2FuaXphdGlvbjEQMA4GA1UE
# BRMHMjcxMzM1NTELMAkGA1UEBhMCQ0ExEDAOBgNVBAgTB09udGFyaW8xEDAOBgNV
# BAcTB1Rvcm9udG8xFDASBgNVBAoTC09sbGFtYSBJbmMuMRQwEgYDVQQDEwtPbGxh
# bWEgSW5jLjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABOu+JJvByTtTQ93eCUqG
# t67dpHkGv6bdjy+Dxsd1ds42j+4lN65CdoRVohSIk+ZRe3rAjHhMLsY/JctPjUNZ
# liyjggHDMIIBvzAfBgNVHSMEGDAWgBTXHcf6xvqCdCBFcTQSL1XVmEGSXjAdBgNV
# HQ4EFgQUcZHxF/t8wVp8BfYi5Ql/kB+v11cwPQYDVR0gBDYwNDAyBgVngQwBAzAp
# MCcGCCsGAQUFBwIBFhtodHRwOi8vd3d3LmRpZ2ljZXJ0LmNvbS9DUFMwDgYDVR0P
# AQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMDMIGNBgNVHR8EgYUwgYIwP6A9
# oDuGOWh0dHA6Ly9jcmwzLmRpZ2ljZXJ0LmNvbS9EaWdpQ2VydEc1Q1NFQ0NTSEEz
# ODQyMDIxQ0ExLmNybDA/oD2gO4Y5aHR0cDovL2NybDQuZGlnaWNlcnQuY29tL0Rp
# Z2lDZXJ0RzVDU0VDQ1NIQTM4NDIwMjFDQTEuY3JsMH4GCCsGAQUFBwEBBHIwcDAk
# BggrBgEFBQcwAYYYaHR0cDovL29jc3AuZGlnaWNlcnQuY29tMEgGCCsGAQUFBzAC
# hjxodHRwOi8vY2FjZXJ0cy5kaWdpY2VydC5jb20vRGlnaUNlcnRHNUNTRUNDU0hB
# Mzg0MjAyMUNBMS5jcnQwCQYDVR0TBAIwADAKBggqhkjOPQQDAwNoADBlAjB12Dbe
# HuL82JX96A/owZ0BqDNsE+dxygmPJzk2kRD1SaTuPvYNoHkpAObH/aVqI1YCMQD2
# YFytRXQZb3EO00FX8RWX3HbEcUiBxFiO5jp1FRhOfvxqAPrzD+U+V+Mr3cwWXa8w
# ggWNMIIEdaADAgECAhAOmxiO+dAt5+/bUOIIQBhaMA0GCSqGSIb3DQEBDAUAMGUx
# CzAJBgNVBAYTAlVTMRUwEwYDVQQKEwxEaWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3
# dy5kaWdpY2VydC5jb20xJDAiBgNVBAMTG0RpZ2lDZXJ0IEFzc3VyZWQgSUQgUm9v
# dCBDQTAeFw0yMjA4MDEwMDAwMDBaFw0zMTExMDkyMzU5NTlaMGIxCzAJBgNVBAYT
# AlVTMRUwEwYDVQQKEwxEaWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3dy5kaWdpY2Vy
# dC5jb20xITAfBgNVBAMTGERpZ2lDZXJ0IFRydXN0ZWQgUm9vdCBHNDCCAiIwDQYJ
# KoZIhvcNAQEBBQADggIPADCCAgoCggIBAL/mkHNo3rvkXUo8MCIwaTPswqclLskh
# PfKK2FnC4SmnPVirdprNrnsbhA3EMB/zG6Q4FutWxpdtHauyefLKEdLkX9YFPFIP
# Uh/GnhWlfr6fqVcWWVVyr2iTcMKyunWZanMylNEQRBAu34LzB4TmdDttceItDBvu
# INXJIB1jKS3O7F5OyJP4IWGbNOsFxl7sWxq868nPzaw0QF+xembud8hIqGZXV59U
# WI4MK7dPpzDZVu7Ke13jrclPXuU15zHL2pNe3I6PgNq2kZhAkHnDeMe2scS1ahg4
# AxCN2NQ3pC4FfYj1gj4QkXCrVYJBMtfbBHMqbpEBfCFM1LyuGwN1XXhm2ToxRJoz
# QL8I11pJpMLmqaBn3aQnvKFPObURWBf3JFxGj2T3wWmIdph2PVldQnaHiZdpekjw
# 4KISG2aadMreSx7nDmOu5tTvkpI6nj3cAORFJYm2mkQZK37AlLTSYW3rM9nF30sE
# AMx9HJXDj/chsrIRt7t/8tWMcCxBYKqxYxhElRp2Yn72gLD76GSmM9GJB+G9t+ZD
# pBi4pncB4Q+UDCEdslQpJYls5Q5SUUd0viastkF13nqsX40/ybzTQRESW+UQUOsx
# xcpyFiIJ33xMdT9j7CFfxCBRa2+xq4aLT8LWRV+dIPyhHsXAj6KxfgommfXkaS+Y
# HS312amyHeUbAgMBAAGjggE6MIIBNjAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQW
# BBTs1+OC0nFdZEzfLmc/57qYrhwPTzAfBgNVHSMEGDAWgBRF66Kv9JLLgjEtUYun
# pyGd823IDzAOBgNVHQ8BAf8EBAMCAYYweQYIKwYBBQUHAQEEbTBrMCQGCCsGAQUF
# BzABhhhodHRwOi8vb2NzcC5kaWdpY2VydC5jb20wQwYIKwYBBQUHMAKGN2h0dHA6
# Ly9jYWNlcnRzLmRpZ2ljZXJ0LmNvbS9EaWdpQ2VydEFzc3VyZWRJRFJvb3RDQS5j
# cnQwRQYDVR0fBD4wPDA6oDigNoY0aHR0cDovL2NybDMuZGlnaWNlcnQuY29tL0Rp
# Z2lDZXJ0QXNzdXJlZElEUm9vdENBLmNybDARBgNVHSAECjAIMAYGBFUdIAAwDQYJ
# KoZIhvcNAQEMBQADggEBAHCgv0NcVec4X6CjdBs9thbX979XB72arKGHLOyFXqka
# uyL4hxppVCLtpIh3bb0aFPQTSnovLbc47/T/gLn4offyct4kvFIDyE7QKt76LVbP
# +fT3rDB6mouyXtTP0UNEm0Mh65ZyoUi0mcudT6cGAxN3J0TU53/oWajwvy8Lpuny
# NDzs9wPHh6jSTEAZNUZqaVSwuKFWjuyk1T3osdz9HNj0d1pcVIxv76FQPfx2CWiE
# n2/K2yCNNWAcAgPLILCsWKAOQGPFmCLBsln1VWvPJ6tsds5vIy30fnFqI2si/xK4
# VC0nftg62fC2h5b9W9FcrBjDTZ9ztwGpn1eqXijiuZQwgga0MIIEnKADAgECAhAN
# x6xXBf8hmS5AQyIMOkmGMA0GCSqGSIb3DQEBCwUAMGIxCzAJBgNVBAYTAlVTMRUw
# EwYDVQQKEwxEaWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3dy5kaWdpY2VydC5jb20x
# ITAfBgNVBAMTGERpZ2lDZXJ0IFRydXN0ZWQgUm9vdCBHNDAeFw0yNTA1MDcwMDAw
# MDBaFw0zODAxMTQyMzU5NTlaMGkxCzAJBgNVBAYTAlVTMRcwFQYDVQQKEw5EaWdp
# Q2VydCwgSW5jLjFBMD8GA1UEAxM4RGlnaUNlcnQgVHJ1c3RlZCBHNCBUaW1lU3Rh
# bXBpbmcgUlNBNDA5NiBTSEEyNTYgMjAyNSBDQTEwggIiMA0GCSqGSIb3DQEBAQUA
# A4ICDwAwggIKAoICAQC0eDHTCphBcr48RsAcrHXbo0ZodLRRF51NrY0NlLWZloMs
# VO1DahGPNRcybEKq+RuwOnPhof6pvF4uGjwjqNjfEvUi6wuim5bap+0lgloM2zX4
# kftn5B1IpYzTqpyFQ/4Bt0mAxAHeHYNnQxqXmRinvuNgxVBdJkf77S2uPoCj7GH8
# BLuxBG5AvftBdsOECS1UkxBvMgEdgkFiDNYiOTx4OtiFcMSkqTtF2hfQz3zQSku2
# Ws3IfDReb6e3mmdglTcaarps0wjUjsZvkgFkriK9tUKJm/s80FiocSk1VYLZlDwF
# t+cVFBURJg6zMUjZa/zbCclF83bRVFLeGkuAhHiGPMvSGmhgaTzVyhYn4p0+8y9o
# HRaQT/aofEnS5xLrfxnGpTXiUOeSLsJygoLPp66bkDX1ZlAeSpQl92QOMeRxykvq
# 6gbylsXQskBBBnGy3tW/AMOMCZIVNSaz7BX8VtYGqLt9MmeOreGPRdtBx3yGOP+r
# x3rKWDEJlIqLXvJWnY0v5ydPpOjL6s36czwzsucuoKs7Yk/ehb//Wx+5kMqIMRvU
# BDx6z1ev+7psNOdgJMoiwOrUG2ZdSoQbU2rMkpLiQ6bGRinZbI4OLu9BMIFm1UUl
# 9VnePs6BaaeEWvjJSjNm2qA+sdFUeEY0qVjPKOWug/G6X5uAiynM7Bu2ayBjUwID
# AQABo4IBXTCCAVkwEgYDVR0TAQH/BAgwBgEB/wIBADAdBgNVHQ4EFgQU729TSunk
# Bnx6yuKQVvYv1Ensy04wHwYDVR0jBBgwFoAU7NfjgtJxXWRM3y5nP+e6mK4cD08w
# DgYDVR0PAQH/BAQDAgGGMBMGA1UdJQQMMAoGCCsGAQUFBwMIMHcGCCsGAQUFBwEB
# BGswaTAkBggrBgEFBQcwAYYYaHR0cDovL29jc3AuZGlnaWNlcnQuY29tMEEGCCsG
# AQUFBzAChjVodHRwOi8vY2FjZXJ0cy5kaWdpY2VydC5jb20vRGlnaUNlcnRUcnVz
# dGVkUm9vdEc0LmNydDBDBgNVHR8EPDA6MDigNqA0hjJodHRwOi8vY3JsMy5kaWdp
# Y2VydC5jb20vRGlnaUNlcnRUcnVzdGVkUm9vdEc0LmNybDAgBgNVHSAEGTAXMAgG
# BmeBDAEEAjALBglghkgBhv1sBwEwDQYJKoZIhvcNAQELBQADggIBABfO+xaAHP4H
# PRF2cTC9vgvItTSmf83Qh8WIGjB/T8ObXAZz8OjuhUxjaaFdleMM0lBryPTQM2qE
# JPe36zwbSI/mS83afsl3YTj+IQhQE7jU/kXjjytJgnn0hvrV6hqWGd3rLAUt6vJy
# 9lMDPjTLxLgXf9r5nWMQwr8Myb9rEVKChHyfpzee5kH0F8HABBgr0UdqirZ7bowe
# 9Vj2AIMD8liyrukZ2iA/wdG2th9y1IsA0QF8dTXqvcnTmpfeQh35k5zOCPmSNq1U
# H410ANVko43+Cdmu4y81hjajV/gxdEkMx1NKU4uHQcKfZxAvBAKqMVuqte69M9J6
# A47OvgRaPs+2ykgcGV00TYr2Lr3ty9qIijanrUR3anzEwlvzZiiyfTPjLbnFRsjs
# Yg39OlV8cipDoq7+qNNjqFzeGxcytL5TTLL4ZaoBdqbhOhZ3ZRDUphPvSRmMThi0
# vw9vODRzW6AxnJll38F0cuJG7uEBYTptMSbhdhGQDpOXgpIUsWTjd6xpR6oaQf/D
# Jbg3s6KCLPAlZ66RzIg9sC+NJpud/v4+7RWsWCiKi9EOLLHfMR2ZyJ/+xhCx9yHb
# xtl5TPau1j/1MIDpMPx0LckTetiSuEtQvLsNz3Qbp7wGWqbIiOWCnb5WqxL3/BAP
# vIXKUjPSxyZsq8WhbaM2tszWkPZPubdcMIIG7TCCBNWgAwIBAgIQCoDvGEuN8QWC
# 0cR2p5V0aDANBgkqhkiG9w0BAQsFADBpMQswCQYDVQQGEwJVUzEXMBUGA1UEChMO
# RGlnaUNlcnQsIEluYy4xQTA/BgNVBAMTOERpZ2lDZXJ0IFRydXN0ZWQgRzQgVGlt
# ZVN0YW1waW5nIFJTQTQwOTYgU0hBMjU2IDIwMjUgQ0ExMB4XDTI1MDYwNDAwMDAw
# MFoXDTM2MDkwMzIzNTk1OVowYzELMAkGA1UEBhMCVVMxFzAVBgNVBAoTDkRpZ2lD
# ZXJ0LCBJbmMuMTswOQYDVQQDEzJEaWdpQ2VydCBTSEEyNTYgUlNBNDA5NiBUaW1l
# c3RhbXAgUmVzcG9uZGVyIDIwMjUgMTCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCC
# AgoCggIBANBGrC0Sxp7Q6q5gVrMrV7pvUf+GcAoB38o3zBlCMGMyqJnfFNZx+wvA
# 69HFTBdwbHwBSOeLpvPnZ8ZN+vo8dE2/pPvOx/Vj8TchTySA2R4QKpVD7dvNZh6w
# W2R6kSu9RJt/4QhguSssp3qome7MrxVyfQO9sMx6ZAWjFDYOzDi8SOhPUWlLnh00
# Cll8pjrUcCV3K3E0zz09ldQ//nBZZREr4h/GI6Dxb2UoyrN0ijtUDVHRXdmncOOM
# A3CoB/iUSROUINDT98oksouTMYFOnHoRh6+86Ltc5zjPKHW5KqCvpSduSwhwUmot
# uQhcg9tw2YD3w6ySSSu+3qU8DD+nigNJFmt6LAHvH3KSuNLoZLc1Hf2JNMVL4Q1O
# pbybpMe46YceNA0LfNsnqcnpJeItK/DhKbPxTTuGoX7wJNdoRORVbPR1VVnDuSeH
# VZlc4seAO+6d2sC26/PQPdP51ho1zBp+xUIZkpSFA8vWdoUoHLWnqWU3dCCyFG1r
# oSrgHjSHlq8xymLnjCbSLZ49kPmk8iyyizNDIXj//cOgrY7rlRyTlaCCfw7aSURO
# wnu7zER6EaJ+AliL7ojTdS5PWPsWeupWs7NpChUk555K096V1hE0yZIXe+giAwW0
# 0aHzrDchIc2bQhpp0IoKRR7YufAkprxMiXAJQ1XCmnCfgPf8+3mnAgMBAAGjggGV
# MIIBkTAMBgNVHRMBAf8EAjAAMB0GA1UdDgQWBBTkO/zyMe39/dfzkXFjGVBDz2GM
# 6DAfBgNVHSMEGDAWgBTvb1NK6eQGfHrK4pBW9i/USezLTjAOBgNVHQ8BAf8EBAMC
# B4AwFgYDVR0lAQH/BAwwCgYIKwYBBQUHAwgwgZUGCCsGAQUFBwEBBIGIMIGFMCQG
# CCsGAQUFBzABhhhodHRwOi8vb2NzcC5kaWdpY2VydC5jb20wXQYIKwYBBQUHMAKG
# UWh0dHA6Ly9jYWNlcnRzLmRpZ2ljZXJ0LmNvbS9EaWdpQ2VydFRydXN0ZWRHNFRp
# bWVTdGFtcGluZ1JTQTQwOTZTSEEyNTYyMDI1Q0ExLmNydDBfBgNVHR8EWDBWMFSg
# UqBQhk5odHRwOi8vY3JsMy5kaWdpY2VydC5jb20vRGlnaUNlcnRUcnVzdGVkRzRU
# aW1lU3RhbXBpbmdSU0E0MDk2U0hBMjU2MjAyNUNBMS5jcmwwIAYDVR0gBBkwFzAI
# BgZngQwBBAIwCwYJYIZIAYb9bAcBMA0GCSqGSIb3DQEBCwUAA4ICAQBlKq3xHCcE
# ua5gQezRCESeY0ByIfjk9iJP2zWLpQq1b4URGnwWBdEZD9gBq9fNaNmFj6Eh8/Ym
# RDfxT7C0k8FUFqNh+tshgb4O6Lgjg8K8elC4+oWCqnU/ML9lFfim8/9yJmZSe2F8
# AQ/UdKFOtj7YMTmqPO9mzskgiC3QYIUP2S3HQvHG1FDu+WUqW4daIqToXFE/JQ/E
# ABgfZXLWU0ziTN6R3ygQBHMUBaB5bdrPbF6MRYs03h4obEMnxYOX8VBRKe1uNnzQ
# VTeLni2nHkX/QqvXnNb+YkDFkxUGtMTaiLR9wjxUxu2hECZpqyU1d0IbX6Wq8/gV
# utDojBIFeRlqAcuEVT0cKsb+zJNEsuEB7O7/cuvTQasnM9AWcIQfVjnzrvwiCZ85
# EE8LUkqRhoS3Y50OHgaY7T/lwd6UArb+BOVAkg2oOvol/DJgddJ35XTxfUlQ+8Hg
# gt8l2Yv7roancJIFcbojBcxlRcGG0LIhp6GvReQGgMgYxQbV1S3CrWqZzBt1R9xJ
# gKf47CdxVRd/ndUlQ05oxYy2zRWVFjF7mcr4C34Mj3ocCVccAvlKV9jEnstrniLv
# UxxVZE/rptb7IRE2lskKPIJgbaP5t2nGj/ULLi49xTcBZU8atufk+EMF/cWuiC7P
# OGT75qaL6vdCvHlshtjdNXOCIUjsarfNZzGCBH0wggR5AgEBMGcwUzELMAkGA1UE
# BhMCVVMxFzAVBgNVBAoTDkRpZ2lDZXJ0LCBJbmMuMSswKQYDVQQDEyJEaWdpQ2Vy
# dCBHNSBDUyBFQ0MgU0hBMzg0IDIwMjEgQ0ExAhAJ7AxrOs8vy70Lt0ieOJmZMA0G
# CWCGSAFlAwQCAQUAoHwwEAYKKwYBBAGCNwIBDDECMAAwGQYJKoZIhvcNAQkDMQwG
# CisGAQQBgjcCAQQwHAYKKwYBBAGCNwIBCzEOMAwGCisGAQQBgjcCARUwLwYJKoZI
# hvcNAQkEMSIEIMtCLZtW8+mLjjDOdsmX/KETJTAK1jZJd5rzW+9HjTMDMAsGByqG
# SM49AgEFAARHMEUCIEL1ZC9BEbBp8xfcakpGWkSIkTXzaU/PfH9qrBmzMH6pAiEA
# kj3aALfiJ9AdtLtsbtLsHN3nwNi6vIYmi9P5YXpmSW2hggMmMIIDIgYJKoZIhvcN
# AQkGMYIDEzCCAw8CAQEwfTBpMQswCQYDVQQGEwJVUzEXMBUGA1UEChMORGlnaUNl
# cnQsIEluYy4xQTA/BgNVBAMTOERpZ2lDZXJ0IFRydXN0ZWQgRzQgVGltZVN0YW1w
# aW5nIFJTQTQwOTYgU0hBMjU2IDIwMjUgQ0ExAhAKgO8YS43xBYLRxHanlXRoMA0G
# CWCGSAFlAwQCAQUAoGkwGAYJKoZIhvcNAQkDMQsGCSqGSIb3DQEHATAcBgkqhkiG
# 9w0BCQUxDxcNMjYwNTE0MjI1NzI5WjAvBgkqhkiG9w0BCQQxIgQgn9H6KePmN2SQ
# VN+9sNE6MYXLpyCcG2MbIlBUKzdadJcwDQYJKoZIhvcNAQEBBQAEggIApg14MTVp
# C8IAgSnPQlUIWjfweT+zSpRKlykHipGvtXs110txMfSepzTH4RM3kM7kQCsTt4om
# r2LBrNS0kaWrppTVRlWcV66NcrOLKAnWiiHOKvCsyY9yEtJLPMk1z9x2qFA6oaKB
# F5ehQ9M2jfnxDScQidkc5A+vj5ToTijRuBRIZ9ESnj6NiLrEME/Z1SaMYQ9MUTYW
# kqlR9squuRWPUh9dcHQunoF5+340B8pyrgdLVW3D1rp1z2x62vzWGcGYCb3BAKPy
# xTph8tP8GTRXZH+lF078+iLGKf4m+zEBbqfiO8H4Age6q9nVWiUYNRiA1Ljj2EIr
# QQbMSfj1/whdU4Lq9YDa1HHegloPyjgtQ+Mx7hDgdkP55JA29+RCiCw4TPuSDxEW
# J0y8bhV+7r6HjrfvkelfH/Ep993nq04dFawB/j5UTvv2uHHOTYh+QbG7SY4b82bZ
# Aco6sWtAKsu6GcW0eFTXPxkpyBbs7j132Y6YJ4aRJzMiQcH+plpi5JZB2e+9L3Al
# djg6B3cRLwFh9sSyW1Ih2/d0GVTuavNvuq6iTl6MuAnt0+uwRcpRWrPiuavqTZxE
# k8ibqNfoANUo6AN5P4OcaYqSXuKZg0Eaa5+X2vIW/EA7GnAaKY8yhmHUZ95OMXO2
# xOjn09aFPoGcsYW85b7S22QWuYL2hzoXz8A=
# SIG # End signature block
