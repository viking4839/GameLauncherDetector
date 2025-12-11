# VR Logger Core Automation
# Manages Node.js server and ngrok tunnel automatically
# =====================================================

param(
    [string]$NodeJSPath = "C:\Users\charles\Documents\WEB DATA PROJECT\CentralLogger\Central-Log-Server",
    [string]$VRLoggerScriptPath = "C:\Users\charles\Documents\WEB DATA PROJECT\CentralLogger\VRLoggerClient\logger1.ps1",
    [int]$CheckInterval = 30
)


# === CONFIGURATION ===
$logFolder = "C:\Users\charles\Documents\WEB DATA PROJECT\vrlogger"
$automationLog = Join-Path $logFolder "automation.log"
$nodeProcess = $null
$ngrokProcess = $null
$currentNgrokUrl = $null

# === FUNCTIONS ===
function Write-Log {
    param([string]$Message, [string]$Type = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Type] $Message"
    Write-Host $logEntry -ForegroundColor $(if($Type -eq "ERROR"){"Red"}elseif($Type -eq "WARNING"){"Yellow"}else{"Green"})
    Add-Content -Path $automationLog -Value $logEntry
}

function Start-NodeServer {
    try {
        Write-Log "Starting Node.js server..."
        
        # Kill existing Node processes
        Stop-Process -Name node -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        
        # Start Node.js server
        $script:nodeProcess = Start-Process -FilePath "node" -ArgumentList "server.js" -WorkingDirectory $NodeJSPath -PassThru -WindowStyle Hidden
        
        # Wait for server to start
        for ($i = 1; $i -le 10; $i++) {
            Start-Sleep -Seconds 2
            try {
                $health = Invoke-RestMethod "http://localhost:8080/api/health" -TimeoutSec 5
                Write-Log "✅ Node.js server started successfully (PID: $($nodeProcess.Id))"
                return $true
            } catch {
                if ($i -eq 10) { throw }
            }
        }
    }
    catch {
        Write-Log "❌ Failed to start Node.js server: $($_.Exception.Message)" -Type "ERROR"
        return $false
    }
}

function Start-NgrokTunnel {
    try {
        Write-Log "Starting ngrok tunnel..."
        
        # Kill existing ngrok processes
        Stop-Process -Name ngrok -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        
        # Start ngrok
        $script:ngrokProcess = Start-Process -FilePath "ngrok" -ArgumentList "http 8080" -PassThru -WindowStyle Hidden
        
        # Wait for ngrok to start and get URL
        for ($i = 1; $i -le 10; $i++) {
            Start-Sleep -Seconds 3
            $url = Get-NgrokUrl
            if ($url) {
                $script:currentNgrokUrl = $url
                Write-Log "✅ Ngrok tunnel started: $currentNgrokUrl"
                return $true
            }
            if ($i -eq 10) { throw "Timeout waiting for ngrok" }
        }
    }
    catch {
        Write-Log "❌ Failed to start ngrok: $($_.Exception.Message)" -Type "ERROR"
        return $false
    }
}

function Get-NgrokUrl {
    try {
        $tunnels = Invoke-RestMethod "http://localhost:4040/api/tunnels" -TimeoutSec 3
        $httpsTunnel = $tunnels.tunnels | Where-Object { $_.proto -eq "https" } | Select-Object -First 1
        return $httpsTunnel.public_url
    }
    catch {
        return $null
    }
}

function Update-VRLoggerNgrokUrl {
    param([string]$NewUrl)
    
    try {
        if (-not (Test-Path $VRLoggerScriptPath)) {
            Write-Log "VR Logger script not found: $VRLoggerScriptPath" -Type "WARNING"
            return $false
        }
        
        $content = Get-Content $VRLoggerScriptPath -Raw
        
        # Update the ngrok URL in the script
        $pattern = '\$ngrokPublicUrl\s*=\s*["'']https://[^"'']+["'']'
        $replacement = "`$ngrokPublicUrl = `"$NewUrl`""
        
        if ($content -match $pattern) {
            $newContent = $content -replace $pattern, $replacement
            Set-Content -Path $VRLoggerScriptPath -Value $newContent
            Write-Log "✅ Updated VR Logger script with new ngrok URL: $NewUrl"
            return $true
        } else {
            Write-Log "❌ Could not find ngrok URL pattern in VR Logger script" -Type "WARNING"
            return $false
        }
    }
    catch {
        Write-Log "❌ Failed to update VR Logger script: $($_.Exception.Message)" -Type "ERROR"
        return $false
    }
}

function Test-NodeServer {
    try {
        $health = Invoke-RestMethod "http://localhost:8080/api/health" -TimeoutSec 5
        return $true
    }
    catch {
        return $false
    }
}

function Test-NgrokTunnel {
    return (Get-Process -Name ngrok -ErrorAction SilentlyContinue) -ne $null
}

function Restart-ServicesIfNeeded {
    # Check Node.js server
    if (-not (Test-NodeServer)) {
        Write-Log "🔄 Node.js server not responding, restarting..." -Type "WARNING"
        Start-NodeServer
    }
    
    # Check ngrok tunnel
    if (-not (Test-NgrokTunnel)) {
        Write-Log "🔄 Ngrok not running, restarting..." -Type "WARNING"
        Start-NgrokTunnel
        return
    }
    
    # Check if ngrok URL changed
    $currentUrl = Get-NgrokUrl
    if ($currentUrl -and $currentUrl -ne $script:currentNgrokUrl) {
        Write-Log "🔄 Ngrok URL changed: $currentUrl"
        $script:currentNgrokUrl = $currentUrl
        Update-VRLoggerNgrokUrl -NewUrl $currentUrl
    }
}

function Stop-AllServices {
    Write-Log "Stopping all services..."
    
    if ($nodeProcess -and -not $nodeProcess.HasExited) {
        $nodeProcess.Kill()
        Write-Log "Node.js server stopped"
    }
    
    if ($ngrokProcess -and -not $ngrokProcess.HasExited) {
        $ngrokProcess.Kill()
        Write-Log "Ngrok stopped"
    }
    
    # Force kill any remaining processes
    Stop-Process -Name node -Force -ErrorAction SilentlyContinue
    Stop-Process -Name ngrok -Force -ErrorAction SilentlyContinue
}

# === MAIN AUTOMATION ===
function Start-CoreAutomation {
    Write-Log "🚀 VR Logger Core Automation Started"
    Write-Log "Node.js Path: $NodeJSPath"
    Write-Log "VR Logger Script: $VRLoggerScriptPath"
    Write-Log "Check Interval: $CheckInterval seconds"
    
    # Register cleanup on exit
    Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
        Stop-AllServices
        Write-Log "🛑 Core Automation Stopped"
    }
    
    # Initial startup
    Write-Log "Starting initial services..."
    $nodeStarted = Start-NodeServer
    $ngrokStarted = Start-NgrokTunnel
    
    if ($nodeStarted -and $ngrokStarted -and $currentNgrokUrl) {
        Update-VRLoggerNgrokUrl -NewUrl $currentNgrokUrl
        Write-Log "✅ All services started successfully"
    } else {
        Write-Log "❌ Some services failed to start" -Type "ERROR"
    }
    
    # Main monitoring loop
    while ($true) {
        try {
            Restart-ServicesIfNeeded
            Start-Sleep -Seconds $CheckInterval
        }
        catch {
            Write-Log "Error in monitoring loop: $($_.Exception.Message)" -Type "ERROR"
            Start-Sleep -Seconds $CheckInterval
        }
    }
}

# === START SCRIPT ===
try {
    # Create log directory
    if (-not (Test-Path $logFolder)) {
        New-Item -ItemType Directory -Path $logFolder -Force | Out-Null
    }
    
    Write-Log "=== VR Logger Core Automation Starting ==="
    Start-CoreAutomation
}
catch {
    Write-Log "Failed to start automation: $($_.Exception.Message)" -Type "ERROR"
    Stop-AllServices
    exit 1
}