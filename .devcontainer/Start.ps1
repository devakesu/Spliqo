<#
.SYNOPSIS
    Spliqo Dev-Environment & ADB Bridge Launcher for Windows.
    Connects Android Emulator / Physical Device from Windows Host to DevContainer.

.PARAMETER Mode
    "Emulator", "Physical", or "Skip".
#>
param(
    [ValidateSet("Emulator", "Physical", "Skip")]
    [string]$Mode
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$User = "vscode"

# Ensure WSL SSH agent socket is initialized before Docker mounts it
Write-Host "[WSL] Initializing WSL SSH Relay..." -ForegroundColor Cyan
wsl --exec bash -c 'source ~/.bashrc' 2>$null

Write-Host "`n[Spliqo] Initializing Windows Development Bridge..." -ForegroundColor Cyan

# 1. Verify Docker Desktop
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host "[ERROR] Docker CLI not found on host." -ForegroundColor Red
    exit 1
}

if (!(docker info 2>$null)) {
    Write-Host "[ERROR] Docker daemon is not accessible. Ensure Docker Desktop is running." -ForegroundColor Red
    exit 1
}

# Find DevContainer name dynamically or fall back to default
$ContainerName = $(docker ps --filter "label=devcontainer.local_folder" --format "{{.Names}}" 2>$null | Select-Object -First 1)
if (-not $ContainerName) {
    $ContainerName = "Spliqo_Sandbox"
}

$Status = (docker inspect -f '{{.State.Status}}' $ContainerName 2>$null).Trim()
if ($Status -ne "running") {
    Write-Host "[Docker] Starting container $ContainerName..." -ForegroundColor Cyan
    docker start $ContainerName > $null
    Start-Sleep -Seconds 2
}

# 2. Select Debug Target
if (-not $Mode) {
    Write-Host "`n[Target] Select Debug Target Environment:" -ForegroundColor Magenta
    Write-Host " [1] Android Emulator (Host GPU Accelerated)" -ForegroundColor Cyan
    Write-Host " [2] Physical Device (Wi-Fi ADB)" -ForegroundColor Cyan
    Write-Host " [3] Skip ADB (Container Only)" -ForegroundColor Cyan
    $Choice = Read-Host "Enter selection (1, 2, or 3)"
    
    if ($Choice -eq "3") { $Mode = "Skip" }
    elseif ($Choice -eq "2") { $Mode = "Physical" }
    else { $Mode = "Emulator" }
}

$EmulatorProc = $null

if ($Mode -ne "Skip") {
    # Reset ADB on container to start fresh
    docker exec -u $User $ContainerName adb kill-server 2>$null
    Write-Host "`n[ADB] Ensuring Host ADB Server is listening on all interfaces (-a)..." -ForegroundColor Cyan
    # Stop any localhost-bound ADB server to re-bind with -a
    adb kill-server 2>$null
    Start-Process adb -ArgumentList "-a nodaemon server" -WindowStyle Hidden
    Start-Sleep -Seconds 2

    if ($Mode -eq "Physical") {
        Write-Host "[Device] Preparing Physical Device via USB/Wi-Fi..." -ForegroundColor Cyan
        adb start-server | Out-Null
        
        # 1. Fetch device Wi-Fi IP while USB is attached
        $RouteOutput = adb shell ip route 2>$null
        $DeviceIp = ($RouteOutput | Select-String -Pattern 'src\s+(\d+\.\d+\.\d+\.\d+)').Matches.Groups[1].Value

        if (-not $DeviceIp) {
            Write-Host "[WARN] Could not auto-detect device Wi-Fi IP. Ensure USB debugging is authorized." -ForegroundColor Yellow
            $DeviceIp = Read-Host "Enter device Wi-Fi IP manually (e.g. 192.168.1.50)"
        }

        if ($DeviceIp) {
            # 2. Switch phone to TCP mode on host
            Write-Host "[ADB] Switching device to TCP mode (Port 5555)..." -ForegroundColor Cyan
            adb tcpip 5555 | Out-Null
            Start-Sleep -Seconds 2

            # 3. Connect Host ADB over Wi-Fi first to authenticate key pair
            Write-Host "[ADB] Connecting Windows Host ADB to ${DeviceIp}:5555..." -ForegroundColor Cyan
            adb connect "${DeviceIp}:5555" | Out-Null
            Start-Sleep -Seconds 1

            if (docker ps -q -f name="$ContainerName" 2>$null) {
                Write-Host "[Container] Connecting Container ADB to Device IP: ${DeviceIp}:5555..." -ForegroundColor Green
                docker exec -u $User $ContainerName adb connect "${DeviceIp}:5555" | Out-Null
            }
        }
    } else {
        Write-Host "[AVD] Checking Local Android Emulator..." -ForegroundColor Cyan
        $emuState = (adb -e get-state 2>$null)
        if ($emuState -ne "device") {
            Write-Host "   [AVD] Inspecting available AVD emulators..." -ForegroundColor Cyan
            [string[]]$avds = @(emulator -list-avds 2>$null | Where-Object { $_ -and $_.Trim() -ne "" })
            
            $targetAvd = $null
            if ($avds.Length -gt 1) {
                Write-Host "`n[AVD] Available Android Virtual Devices (AVDs):" -ForegroundColor Magenta
                for ($idx = 0; $idx -lt $avds.Length; $idx++) {
                    Write-Host " [$($idx + 1)] $($avds[$idx])" -ForegroundColor Cyan
                }
                $selection = Read-Host "Select AVD to launch (1-$($avds.Length)) [Default: 1]"
                if ($selection -match '^\d+$' -and [int]$selection -ge 1 -and [int]$selection -le $avds.Length) {
                    $targetAvd = $avds[[int]$selection - 1]
                } else {
                    $targetAvd = $avds[0]
                }
            } elseif ($avds.Length -eq 1) {
                $targetAvd = $avds[0]
                Write-Host "   [AVD] Selected AVD: $targetAvd" -ForegroundColor Green
            } else {
                $manualAvd = Read-Host "No AVD found with 'emulator -list-avds'. Enter AVD name [Default: Pixel_10_Pro_XL]"
                $targetAvd = if ($manualAvd) { $manualAvd } else { "Pixel_10_Pro_XL" }
            }

            Write-Host "   [AVD] Launching AVD emulator: $targetAvd..." -ForegroundColor Cyan
            $EmulatorProc = Start-Process emulator -ArgumentList "-avd $targetAvd -netdelay none -netspeed full" -PassThru -WindowStyle Hidden
            
            Write-Host "   [AVD] Waiting for Emulator to complete boot..." -ForegroundColor Cyan
            for ($i = 0; $i -lt 35; $i++) {
                $emuState = (adb -e get-state 2>$null)
                if ($emuState -eq "device") { break }
                Start-Sleep -Seconds 2
            }
        }
        
        if ($emuState -eq "device") {
            Write-Host "   [OK] Android Emulator is online and registered on host." -ForegroundColor Green
            if (docker ps -q -f name="$ContainerName" 2>$null) {
                docker exec -u $User $ContainerName adb connect host.docker.internal:5555 2>$null | Out-Null
            }
        } else {
            Write-Host "[WARN] Emulator took too long to boot. Check Android Studio Device Manager." -ForegroundColor Yellow
        }
    }

    $retryCount = 0
    $authorizedDevice = $null
    
    while ($retryCount -lt 15) {
        $deviceLines = (docker exec -u $User $ContainerName adb devices 2>$null) | Where-Object { $_ -match '\s+device$' }
        if ($deviceLines) {
            $authorizedDevice = ($deviceLines[0] -split '\s+')[0]
            Write-Host "[OK] Container ADB Connected & Authorized to $authorizedDevice!" -ForegroundColor Green
            break
        }
        Start-Sleep -Seconds 1
        $retryCount++
    }

    if (-not $authorizedDevice) {
        Write-Host "[WARN] ADB connection timed out inside container. You may need to accept an RSA auth prompt on phone screen." -ForegroundColor Yellow
    }

    if (docker ps -q -f name="$ContainerName" 2>$null) {
        Write-Host "`n[ADB] Verifying Container ADB devices list:" -ForegroundColor Cyan
        docker exec -u $User $ContainerName adb devices
    }
} else {
    Write-Host "[ADB] Skipping ADB configuration." -ForegroundColor Cyan
}

Write-Host "`n[Ready] All systems go!" -ForegroundColor Magenta
Write-Host "[Ready] Spliqo Environment ready! You can now run Flutter apps directly inside your container or IDE." -ForegroundColor Green
Read-Host "[STOP] PRESS ENTER TO TEARDOWN ENVIRONMENT [STOP]"

Write-Host "[Cleanup] Tearing down..." -ForegroundColor Cyan

if ($Mode -eq "Emulator") {
    Write-Host "[Cleanup] Terminating emulator..." -ForegroundColor Cyan
    adb -e emu kill 2>$null
    Start-Sleep -Seconds 3
    if ($EmulatorProc) { Stop-Process -Id $EmulatorProc.Id -Force -ErrorAction SilentlyContinue }
} elseif ($Mode -eq "Physical") {
    adb disconnect 2>$null | Out-Null
}

if ($Mode -ne "Skip") {
    docker exec -u $User $ContainerName adb kill-server 2>$null
}

Write-Host "[OK] Environment sanitized. gg." -ForegroundColor Green

# SIG # Begin signature block
# MIIj4QYJKoZIhvcNAQcCoIIj0jCCI84CAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCAGQTtjMGW7ax4F
# wqukZqFg1QAbZqrDQ6EwaZ2TatNcxKCCFXMwghVvMIIIbKADAgECAhB5AZJaK/I/
# h09tcNO0ZuCoMAsGCWCGSAFlAwQDEjATMREwDwYDVQQDDAhkZXZha2VzdTAeFw0y
# NjEyMTcxNzIwNTRaFw0yNzEyMTcxNzQwNTRaMBMxETAPBgNVBAMMCGRldmFrZXN1
# MIIHsjALBglghkgBZQMEAxIDggehAAvevf0QC28u3uu15yU2VaGvMrdeWun0oqwL
# rZob3IaPy04kPpc3m9H6BPsJQIJznPYFMELkosx7xnnOMSGX27ZHWP99DrcG97JB
# gtE82QbafSdib7cm91RPRRU474UP3DkqV4GtA31RAedgmzC5wQFhFavK9vCPHrVY
# 2rfgE+pF0zZLkpStsT+5D3k7uzholGYL2vFBHNaG3WeMA/0NY0SPunDZ3M2pXSJy
# 7A+D+qgviab/YQ4OlvC+GHYoQLb/x7kPgoUbmMys166G1dwFNbyKhLsTqyarf8xa
# /HAOSJfZJtnmG/6rbtZYZq380emiBVM3aG52zS4t21tESOBztNEWcTC9rWRKazjG
# BiDWczQh3EbdaKONd8zQso7eK6P5sHv5IjsVg9gurl5KNR5QajYmtvslQ78t7nOz
# tTwMGDCC9vV2IQyMPASNHSzmYyoY7RFKe62whILkTWNBHtWM9OFVqzNGH6QZLkpa
# db/u1XaGI7ZvqGaO3yBrzrV6oeQdvPPRGsSa5NiHh3aUnTTXYGoUIv0EKXJ3pXDR
# BTUegcOv6yb7KWDF/ZU6nwH1miA2Owvd9QrcdDq0lTjXDBzdWSNFHkjI5gR0cIQb
# WwG9fP6Cl64N9J7FyBAmsOuctVFMbUWt0u4YU92eN7hCb2lEqDyMeh8eaQ0UiXQp
# 0WTnbS8R2zto0Dit2LTOv3qWzM++GvyaXDVKkVJjnMtSk1z/0kvyDAo5tgk41wSC
# Rn6KUutRb14Qi+xZ6rswGDmQfEiHpqBBUNwxD75oV3AJMTcZuIpOk3saHsff0BRs
# SkcbUjgO8pkYqxHN0pWogiZ559kRPabGGdQP5IA/NXwPyS2tuIlFYF6kKR27SAsd
# iVkU95xJLjLavPEENiEJcmxJv7PhUa+bTEpFUcUWpEOB0e11MlNoqMoFwrsQfEss
# mVHXCi/7djELL3Phs39gYN+4InV+5vaEU4FcaAnvYag2A5A4JGiyQZEdrMermIES
# V1xMYx0tR0BWDftNhvvscCh2JYTtrp3sRzrmMs7n5UoC+4TmPeSOq5Yq1k36hduP
# FORRVtxaILyGpKDdvj8YaDlr3vDhFaSFEa8GCT0nRJIjkY3EjX87tTRO1L5sipq8
# IthXijknrDavubnqQL8IcaIt3DVVIABkULiSG9prLcp3S/B0f/dyQwz2Zj0RQX7k
# 1cS7NqQbR0cz5emhm+gAMJuy8LnauWu3R5pEi1jCMpzDI7U2yMCrsWE5APm7+kdo
# uNATNNb9rr7iWuOJLsjlmZVjKYQ+UHzzm9+7INrRl0LlDz6pfN3QKHwhxxmNZYC/
# wDwMbWAbBMyKFnM0ksaR3687VvaTtmxo9Vox0GcdNYZDBkYsI/I/2wXlL/TIDM+C
# MXp9L1AFzDrQFvSZEjZzASUKhiPaBX0ElMQA3l1jiUHMnq9UkvYFXvOxNUJqkQXS
# 6IiH0aew+JJ4CAEsKdAfNvFPc9AFkGznCLtkvbDItfX2Ou3gUlChxLC/FtP6G7k+
# l2uGLZlb6XllE3qJcT1NY4514UmZbSD5cjhnJHuvDSl8IcNl6Sqa3CtfCZM/vQoP
# 5OgAjp9WPPPNkHDcDmMZNtenMAfcJGzlK/OHqClYFzw/uR0F1nkG12RTIquiW4tw
# Gl1C26APCk//2gXeWwDbTR9uiK26eiS51pT/f7kQqODVmsRGKkRyladEVEATnHtT
# m+KPlSYz8pwdle0YHPjxzOjCOdYrZYk8K1sv+wEfOhps+69wSPaSD0KgOehIkWpF
# 5J62/1GRkacO2p5sBsiVppMUj02xxlz70bk7VGh6mIzEIAIGL9rAGJUaOjjNJwj4
# oaD9MaF5DkmkVroCEEM+mvF1o2KRz4GcoF6r8nfDu9l1xjvaokdinqrBjzhch31E
# V0rgKM236zHygQzv7+qcyq1S4S9aQKn0smitu2Oy1fHxbBFOE0n6sGLTgfoxGDTu
# cYYxyzAXi1Hc62XIfZGQh1wI2KgyX9gdoR8lJTeZYOlkAdYMYJ9/sFwpjQ2omyRt
# gfrcqC7BqV75RODyKPj8XsejEFpzgW7NELTPSjFIHPQdJaF5Yyw4y9lkIoH0yqxY
# 66T5v1ykfWq3zA1Cm+epihNbeuyBiLhm7PF1KFYC/Z7EMI0qkzd95E2fRwMHlJYh
# zJfzuPr4A9kl1w06bWZOtnlaVGPlWglK9jAizPWYup9Ie9k+VcqWpKes0SwdRts3
# TC8QkrKOCWf/uCjqoInW+99d8AzYWInBJQGny8DEj3JXgRg5wgTvjimJuaVnbZTC
# hHbPa4gAHfN6KyMrvMvGkc3Fqy5c+GcgYUxpi6ZL47Tm52UVtR81GL0wGKppDikn
# JmuoB8h62+Tw6mYAXKGJIJCvFcQsqijAAk/8GZAZkcasmVWsbpHUWgJsXnLfMune
# WdO7g6OwhrO8ez6Xpc3DZ2U2D8djmUESXca4o5TPQ6Mg2JlddwCVylZ+fePdYOBd
# ljK+mUFs4QHqsURW/CJOoMk2qCTWjJaeJ/sDT5TpxzVky0C/1scTH9Quj7qJoreD
# qEZwjDlYId8wC4EVJP+ncEaN/3/K4ct0nqWncIsNHy3M90dtRK2SWZcWt5U+uJ+l
# HIfy4BRbo0YwRDAOBgNVHQ8BAf8EBAMCB4AwEwYDVR0lBAwwCgYIKwYBBQUHAwMw
# HQYDVR0OBBYEFC8Uy9RDWASPCk6tq4q0VloUQWlXMAsGCWCGSAFlAwQDEgOCDO4A
# 1Fz+7rcf4JSxR+MsXRmBKbe8DwjLTwbKPwUbEFQQhqlZcY2+owXcDpVvoFEmIGcF
# ueNYXRyE4JbHuRwhZctA8gBDtCXYAPcXcjZKdRkI61LODcMDHhm6xZ5UV5eRz+an
# owyMKL/m4CeuIGBAkD9CWoLHdCByPdqaKbprHBNC9iVvZpNLCgDzkIy3Cj/HogMO
# gS1rbIS3/5zvGw057BfKQdXFX2JqQ2MOADCo5p5Qoc9WO0W5xPJrP6JPUqkpXME8
# IyVk+ztY5HIYcvPg59/2cECx9Um2dL8FqGukDAPy1FbP8nVgxCxx13KZdH9MngHf
# 5TUug7Rnrz0hFLKQHVXnh7ALoVzvbL2I/5b5v38lzzVKDkeSHKUGqp+zx+UWMuMG
# 20fBQ2h7Y09gQV+5Sha1C3ZavdhtcIVkEGpUEW4otC0epX2BdBj6hz4fYDE4ZIDy
# 3mCHdnzllzH0HFWBjQCtl6udGISHijC/VyCCBnlZaYEKVgWJFPiiHPzgZewq3zLm
# VEt/67VLEIl/emg/VYsk0z8ILl0uRiTU12j1wuZ75Nt/e8yqD6SK4UfAF+koxi/0
# c11Z1UbNwzEA9e/8sYvfpAONxtcZ3R5s3KZq1yUoQRW7uTnqXmSqT5RoahJ0tHQv
# JvVTep45ZUHT2m3j40pDV9XEXgEQUMbtqF0GVDaFK1fOiWQnC27ZP6l2LeQ3oavm
# C4l3eRZNUpnfnmsPSdDNUZpMRkYkBpCyTFzaM9siDafYvY30TdzEN9pZNDqzzj9q
# XVj0hn6NjTBT0kUPLKFB5nGBVXBZ357WkuL+ZW8p54UdyHCQaXV7q4cYIkW9fvVY
# ctDO5W7ukVAm5LRmDGEjAvj8s/LdpfXtHtejfe/FW3qwBqwumdn3kJDWLwwfzELX
# phHKuMsOGfuxaqDENeaHvUx8z7JdvxKs5jnwQuYOFknVG4E/dCJcouo7/HEWZxY0
# 4f4eIqFT+h2qbkIjOR+x/vOxbSv0CyG9maVx0P/H3nRMddZXeYqt9h8qgP9pcnWH
# R8zesHVfUpjaCOQlh/oW8kiS9h3YmAZMzeTt+uM0Zq06rqJcgHIwWhrOUQoxE6Yw
# FnLKu+d8/w+ptUOwwNYAcp3Z2MBXRtvE+944qGSDoQwVwcTbuEqPEmqPNHuCD3IL
# ZjRrMUOepVcv9JGT72tZiBhguxstzzn54/WaD+nGMbsLMHJ6Py01Xh1LVeXSNK+L
# HqKeLVnPKPalAxQVv2lAb5wH8XqaLsOtQSA8z6t7Ak6jJu1OZ9fTUYIZumVk5jN3
# yMzum7jBsWG7jTGejIRcS4baLcY4s4L2+SXclXStsB4yDXiRt39LrqkiDsCBicgq
# i9JzXuSIMxoAMc1rxowIdZy1iqyJAJ9/4VIAuWJtnbnk829IJYQ/QMdl/S4s9Ryu
# vCsuUZqPEixQpz5VfyO71CitjNwzcP+6WtsAaxlFbhnlUynjabcFGszrcAqBXEpC
# cNvbxjuQP/qeP5GRYVG2Gu3rGLe4gs/8XTQeOTp3kx69sYmcQpm8T/ULn/zczeOA
# Xf6ybykXYV81zFnT718MDWqDjZdFQixEzQ4K+vC7Wo2+jo1lBoOGCvicpzXkXbnc
# jL6oQvHLlzfCMor6B4MEnsOcai+8SVUZqOsnH5qCvbZcQ2X6lM4Nly6KKfUNjNup
# dTwpC7BwJv5s0TUEj/z7zHHS8rRUsW1WZC1kwi5nUi3CMAD1fOtU15fz36jhuIqP
# j0p8iZeaQOpw7WnK69FTsR0yfRsZ2CmM7waJ6Smy32/kIq8tcANxUhMET1Gn07bs
# zgahMZqPieiHs3MMbH0fgqM4t/M0m9NJseNXjA1Kkoam7699IOM+2tOlWP+x5Mgy
# 1vJ6h0LXT+g9uq60NAzS0aH1rfwgUazyf8kqAdRuCpzWhQ6PN3GMfPGawcud64tb
# Y+9NbbhaGGICI0zZa0WxlSiCRoIYdGR01WLOArcahhZbReMdMlw7IovYQTtaePhq
# yYCCyKrJrcbjjFLmtOphbDXWBd+BDwIjbCYBz+cq/lu4ETqjwoiwK191pznk1Q+n
# J68Mg6BxZ+Vze3xQ6W9PwMpcWukN+Cx5NFrGqk7mEksjPPD7kI2HhQbn6JDUHMxc
# fkkHb87uIvwoIS2Y9hN4MM4YpkMbVrYRpcz3LtUIugvp4CcjrKz8zxvlIYGzBZBm
# kB/P4xzBNVnlxcNiHrzJcz3f/1/nRAksnaXgxjsjGLd/QCnXAvzJoIUzyKgn6+qQ
# JpdOVW/HmjAnM4CgdUXp9Xk0shGmrdXG2fgmz64uuApiG++5TIqm9DAfqMlB++oD
# jpgbZhRxeLB5KoaORDCr0CmJQAXflYO/7hL/3iN+mqWvrpEIutT/ZTWsz474yFfW
# rtvi3PLRyXqjGmTYdQgkU5FIyij5cQF2QGTNLIOv3YNeVaEJAZHNLx4QmLuw7mo+
# vjW+NCre0CiXB2kcUzJdxHWJ6m33ExegBBGegLIVOD3qNOp5k9w6yVao7nQiDlCG
# gdGb3FOF78uufwmIIgVBiYxaArHvdBYUGBFHL22iTNd4r1cNkPr3iL04NHjlbKXH
# XrJve7gdO6EQg0UC1pauC4tfkYFwJuFtHXdGHytlM6mK3NVvmWIzqKLZhhsVq2vf
# BJAuA0O/jNi/uRL1mbz9aMRwgsJCC+r0s8+hgWaT3lUTVpQSt9nYx9z0SfQpHnag
# Kfy3ZjJolJLjyPAQw3F/7YyDg8hOzesd6+M0KPV/zVuhym/E+bcz2+D9nnyi5YB6
# 2f7GW6QQD3NzOugsh6U8woriaRVPByXpi3cX8ouYA65vCPqO1QaSMER+Pmqc6l7X
# 5STr5PJzYGIYckiuZ8pAuvIlsJ6b3PTLxVrWjiEB8OTeGG6xErqe2LMYjW+SR9Bg
# PZ3x5uMEhKkjOiSMHudu0yRbIKRvLA/HeO0/2T4dcbBQzzvMaWQunTC6xeW42ACQ
# HkwGpAb/jA7hgxUGZ/p1Z4gOwrtmHy5qDfVIPjHP9fKyDkb+82arv1jCjr7VUTXG
# XUKcPGge2Mi0eMCDKViRj+DcHHIBeBi6IzWhMEgIheqXGmWjOabw8Cie5rC96wRU
# VK4TvV1OqlJA5gR+is6NhZYOe426S7kVMKeZwGL7VXRRIc2u/VxMcpd+c1ZcqcbT
# MmOBnd63S/g+0xhG92VqH8YWBgXcEUIB6IEr2ODj6kBywhNEViVF5RQ+NeK2JTJr
# 2ksWi4846XzLwj1OKRJCHNdsrix2USTUtSOCseLCn0Ig79B17l2eKFGgP/Bg2Kyi
# oTNf8ywF/zzlJ/MXfmXqNJ51Q0f0bqJnsjWiwG6NSpLuuFxsNXN3i3kvieFDdv7x
# Q8PSrhs1cvrTRjmxI9ZCJxZhZhf3oh+NTnUB1dJMGyC3Px4sp1y0WhXUkYEe1bKL
# LOK7p77ZhFaQze2KG7L61SE0/J1QnF7c+yV84kJURP2f5KAQoI+GFiO96zZa+spq
# yAeMjAvu0o69ZRTCHMCeHRqeVzkvadyUlSXudfDuUGcm03K+WyqH/Jnv3GsFrSdn
# a713FsCoznzQychUTwAFoPPM/i1ulGfin28n5UzF5DyKHs6xK/Dke3Dd0L7OhqWl
# 7RzNAvSIf7kYuD0DYxuP7oH5jEhlI51Dp8Erx76YZ1+nMDpARCExrYE8j531u8q9
# rsxQ5IBvXIvRUcLaxVbHW41RB05MgNRZL69uh/ozRa4jq5LIc/MzAryaLwA/01zK
# atGrcXIRrF8dW71jFbqeVHN8CED36ZdH8hZzUfg42UyXyA4hFxK4P83UwUL04cXy
# KTK0cjlSKqq2sT431QJvB3wHizkeijR0sbKtxyUBrR5+bhDksRP7yttQZy9l3P4d
# PUC3f8jYMnI476o797ED5mwWX6CZLtYzVu0bm3lqaVsv5MIZ/rakYO4ERbPFrJPf
# 2iHySF9oge7vG8dYMqtuVeeUpHTqdmeaCh628mPVV7+nWbv3VhFE+hB9+7hCDN0W
# rbfg1AKZvmlLCI1oAb0E+MUbKe+wfghlEPVBQSA4nZ7PpjUkwbAEN8ZiA5sg46KN
# lJ01COAURxQkaBvmuYgYn4tcKM/UUmjk7OE0GqcKBVKOSOqd0gTBZiWZiCJUMZnC
# agxHeSzw04xmY2q0NMopaWVw7leOp5nPwwCSP+semTUuvgokQeS4/kDMOz8nWfje
# N0717imeCSzcABXK72CaD4U7FAr+/+WrBXvIqGgM4e4FbKHM8htOLT1qts2BzQoR
# t83QL+cTZf84GvKgSw0dMUq8pX7ofb9NJyyTreWkDaL5LOPcI//oMLMG8waOUeZa
# K5HnAFajSfIP7cISYrIw1ztjaAZKhsDHyaRkEucxP44AARY3gYuQpKvI1t/h8f1U
# YWV0p6+40tTtAElMd5uy0xkiSEqy4/UBGFSMxAYaK4OezNLeAAAADxkgJyw0MYIN
# xDCCDcACAQEwJzATMREwDwYDVQQDDAhkZXZha2VzdQIQeQGSWivyP4dPbXDTtGbg
# qDANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3AgEMMQowCKACgAChAoAAMBkG
# CSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisGAQQBgjcCAQsxDjAMBgorBgEE
# AYI3AgEVMC8GCSqGSIb3DQEJBDEiBCBIEtjgRZ0+pC8D+dfjjMQzbcIZ18dUB+3s
# vp7k5ks5bDALBglghkgBZQMEAxIEggztdLRdrASOI8hQYRCE7jaU3LgLzdXLpNuR
# +lGUl3XQGPBN4nbbiTkRcTbnhhumTDGiGoVxG47XyvYb7sgwJN70TjsWTb8VYfOU
# 4FH7sv2vmCIWJ9nVGD+7y8ckHI2dz5fqxeN6KX13n2+6MH9t8I/MUEBfMeLSiN6c
# hqtfIBEDNL04LlE9EYzH4bFVVgebbCVz0JBpQefLKQ25EALpW/Vf1GmZVD21eKm4
# OyZ4BfIZSaJ8m+7yfKqTviroE19FgPYxQmWc5pFKMrlAsttwdM+bTS6Jy1e8gE0F
# 4dqf3v6jUln1QE/0a5VNwp/7CBggyngNnwpszWMfxGoziIpsD0F99lpQh37n8Eba
# vskp21atmxncLVp07ZbZ+vkNq9pwKbeMJG3+hUdYjmlp7o6vhvH3NAIiMGtmDhyq
# k3LVEj/hI70tkGISOfkSpmX921xIDe22eENSHnQX+sStd0x4O4bXKP6+40wFgKba
# 9d+0draWLb9ObEkVWljkrXiu5/UxlEZtLa3Rk5OyA01v3E3hBvKsU5nNGqNWeO9O
# 0IYJzgrez1cMgqppnzFzbEsc50oF5HKWAQspJrcVoWlYRePeMQtxGPa+a6srOht4
# UTLzgJV0H+GUpLLnLDNVVw6BnP6DJhr2QZ4nyv8HUCh6p0UU8DuxOf4Vi88Q/Bb7
# atTX1dj3SIW8w7L04b9N1pdUl6JI29GnXcqnB1b8f22mdmejroVnBz0O4S/L6j1p
# tr+6/NnVNSbbKI6hcTP05sMnsGkOz+h9SdBrx/NtFw89dJllVO9HjbXKz52+Ubkv
# zKWc/C13UV6k77iYmLG6hL1Wzodb3OQnX00WCVr3ismwxurVGmVtdIlnEzeYMwpI
# u9Du+J7KuJ4HZjnGjBbT8hMer64YsebawuFB1QMSDE6mXtye1UKfq8BREZ92eQ4n
# fSXWafuci9VpzPtbhJk0qcKFGRTcFAdviXhQ8W/D4xUkNJgbShRUxHUB/V6FDVpE
# GOX0o3ZFx7+XHKSLDRqT4gRjxOheWteA/UUGsQKEL5TlmL1kLJ+cMaA6VdzszBqw
# hfCf5s2biwW2lYe8p9/g05/uF4BQoRKC1w/dNJ7DXpDSKlXi8ImEwTaonnu8ADEt
# pHh3m/KIk53SkEe35yiJdzrDLGgel0Ruqx8JRYU+bTlaUgQYlPtTkOr0wMzZn+k9
# t+QFD42doZQQgWbfFLywYDVCzanu8r1LdHUA8i/3SMwYt+U0SO4vtZ8+JmF62lU7
# OcsbQX0biKjsohduCr5kT02q0iESs41ZnYgMse0wYPw0LrvwboT0UPpkIfOpEV5B
# mFkoVm9jBDcEYDqH+Mjxf1SYH8obTKe11OmXWx74osmInIBvUpbCHPyx8kTSk+lh
# PVMMDxXv0bbxCfshteLxHTGmBkYeufxCZy0z1khlRwoopc40EU39AB8sPA9cR9jL
# F8nI61+vMIxU7TRM5M9nC5s1f1PGfbjai1lE1H6fnbjJoEz19dRckN8LaFcX8o7F
# MSjBtzWe5TUHiGK7y+EXxc7IukUnMJPeMuCih1xTpdmb99Vfv4FI9CLKUDUvdMYJ
# kjdEpb9DrCYGAOzoHu04uAitwj3bSEvUO5HLVbOfC6XcgLYYNT0QtLY803I0/Sat
# ZIVKqgjOSZhISIrPsPtf8rpHnmgA+EXa5JPcFm+4lAd6VPtUMO+LTn2Hie00qv75
# D/7fvrUsfZGfKYRYcBIFe2xcKA4dZ0d74YeJE4QrUc3SmUxjeLpsfvXMWzXzl0d7
# MMDyUP0PLaGGbj9F+Z/gifDrvm6db8dNi0e2JyVKzpgh7QYQ68O3adnHuAzKDJOY
# fsYUhqTP0xp9i+HddUEFVKwZFNmJ4KKDUIkY3WqjyI8RA098qJ91XUHHMNoGRO6J
# DgPkN4FSGvLdz5cFBJfvMryVkJIfjaIuzi721dIwcM5gG5mDHvpPnitNCsAT+7QZ
# APLTbBhqefcOldwjom18bi/sf1zrke8/BO8xbPiHT6GQzajL4dFTZmaUqPopn6iw
# 4kEwhyjMpbmSLOjpj1v3f3CHubnxQkpIe07KTL5UohQgKlJ8FD9CoRb8qMOxFHmu
# fMJYO18TdjidfqbyztGBTc562SHp9vLao6W+T0d6iAeLKxVHHv35bxqVB3sbDjgx
# PYPgVp4gVjvZDZUZ78y0FuNpBAn2ZfHiCt+BEM7ANoGLnx3eOeHc1kbTVBcgVLIk
# 9H/B4HPX4Pk/ij07Kw2YTw44ceHEemiD9b66Ofd1U2kXE7KkT2uHPTEfVqJuwE67
# UWt5BbuhYR9DIokQxikzgXRIWw1pEPVg8lRJ07DV7VNHncO7pjIXV168+7fVSnit
# YqL1xQmj1V0LRgz1ksF8KIOVct7rwavR1zcJgGa313efrwsdGudo/1nNcxj7Z7vO
# 4jT/0Jq173l3/iNxPg4jTOzfLGrkznBaNPZ18rml6AciNdWd7ajkWEz3oNDNiDLK
# SMDyYz3C2a5nOoF57Aga92c8MWwK3CMTvFVuF0n0NZRzhT/WM292XO5UhinEGdiI
# EEwT5FKIgx5HGK09Ck1Kd/vCTNQZdy4VvxzwBR9ntm1f7eQ3EpAi9f5TS2jeJNEd
# 39hlma2DPq0gTFh+Wa40QWD4bhO1UZckyx70P4NfsDzlQb+8m2jz4mAwpNFtggOk
# 08ElYl3wC/M+Jo2ZsAHOyqpsd8fZZ34ZvJi/raD+WDBazEpVWRlSlw/WCwuQIm7k
# p3NuelK606zgxyQnHliJCf9QyFJ2ujZsctFqJOD6BqFo4An20wI2iTEUWqW4u62E
# qHxzI+/84C81St4OGPF9R7n2xdlhb/Rhd7a75xdn5sjF7CFD3Lqz0mK+UdGczvr5
# pnCl6YV9n/P5VWj1UHnJ2N/SBL282kSYzkrMg/DJOG/FHuH/kbsu2DoS6tWRcBCI
# d66V6PD6sMB/90ht3OKbH+81/gJPu51HncsgREo3Aq9BvFABTBAYfOUNOFPDUWqH
# NSv1pXxL+3XomVNASGpre6E/CT6ZxugFqPU9DmB32NJTyB3s9DyUap77W2sssErc
# NluA/XyNK6Uk1OfTvPTKK7xkxBUirK4uNTM9tK1YjYjLhJ52lMp9dWU4x4nG72ny
# lsMNylnAlxFfmklXXBcpyM7Fmot4m3w0fB7/VpzNXh40+LNiLx1JhNghsqNVdG+X
# 75J9WQF/IJHjkKV7V7SwO0M0dzMBCyT+UmhS/Y2MvGIGZqieojijUwupCwEzAts5
# qdpEcLgyPiil5uI20DT89o7mSlSpNgCtstNTYnY+ZArSC+THporIDQz6FXn3vNp6
# aXmRP8CmxItR1fnmU+wmpBGaDaI5WO9EiR97K7qWm8KkbydZGWPCf4kjnWlRL9q9
# S82lh5KYzGd6eBB7CMd7XfOVAiShO47hRPK60KEjrycP7WllX/NUbPULnB4j+4+l
# SFS9mfiop8HAwbxXWk5vHBNHKchrTCVm8X0MyG94Ysk4Ove//sO6DIXg2CShifPt
# HSCcN/bnxwdEaAo3xykbabjipdmzSEchJpEFoWMeokXVsqp/0P1nlgr2ivJjM4LX
# mxaJ336qiZBYlOTuY69LCCy1dRkFKlQJCB3g7oljd9Pc6C4X4k6dzbjqM3xyQdea
# KI+AsoMa2KfW4WoVhgVQM8kjqdjdWVN+ePQrFesVpd1ysToCh9wCMFDgIHaC7F6k
# 1zkqR4WEtpD1Vbq/Hxv46vIctZawHUqCU1At4Pp5gJ+OngG78+xfOp1MblYXiR6r
# FSRrGarCSs9DImbXEvvfPcg/I3y2Oz2jU/qgO4wTyr5rWkcG69FTQy2bGrdy7krY
# WnhJt9VyVW6BLZqPA4nD7R50SGkuI0uldKw33u4Vq4CtgI8aMkECxJYbnF/rsPTR
# p0vY5yGLvbpFU7Sc1SmrexmaU+dVHsSJrx+advIKpqNIxrWIx1SUIPT2VJD6xyCv
# EhkCFZXHpoOPbFz/A/OVWaynGv9d1d4ho7GehpCFNVcBlgPcu90643Z33HLh4k0Y
# sS9xjPhV/yjs5QH0tp4vngxhG3dhk9dhr5gP9SzMU8jlGjuW8cwfbyJYD4Imn9MS
# b+cL7Kt85nRcMO5WM4svv7fxNLyte5elKVVGyIh45fIDyqjtAbmUNiNjx+180rnN
# Xo7JutUDS/nnCa0ao1VL4SKG4XcxwwCHIbC7mGiacFQxCrB3qvl4jmTiAI69uRxK
# gQWTAEdu7/xcxgnnt91ZGo5Os1bN7V8r4N4i/mvFVVn/osB+9veORJyCxvs/MPEo
# Uh1ARSNl+u0HZtcKDgwiALqSRDiixtA3XZN4DpMIY0yavqY8hML9esEbzzDzoRtI
# 63lrzsTDGOYwRHaCip6hwebr/BA9SW1yi5wLVISGqsPP/xsnOkysu9/gLGPAyPj7
# kfoAAAAAAAAAAAAAAAAACxIaIigq
# SIG # End signature block
