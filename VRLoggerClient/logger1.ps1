# VR Game Launch Logger Script (FINAL + OneDrive Integration + Central Server via ngrok)
# ===============================

# === CONFIGURATION ===
$logFolder       = "C:\Users\charles\Documents\WEB DATA PROJECT\vrlogger"
$summaryFile     = Join-Path $logFolder "Summary.txt"
$csvSummary      = Join-Path $logFolder "Summary.csv"
$checkInterval   = 5
$maxLogFiles     = 200
$computerName    = $env:COMPUTERNAME
$gameSessions = $gameList
$minFullGameMinutes =7
$maxErrorGameMinutes =3

# Ngrok Configuration - USING MANUAL URL
$ngrokApiUrl = "http://127.0.0.1:4040/api/tunnels"
$ngrokCheckInterval = 30
$centralSyncInterval = 1500  # Sync every 25 minutes
$lastCentralSync = Get-Date
$computerId = $env:COMPUTERNAME

# === MANUAL NGROK URL - FORCE USE THIS ===
$ngrokPublicUrl = "https://mustafa-nonmature-audry.ngrok-free.dev"
$centralServerUrl = "$ngrokPublicUrl/api/logs"
$forceManualUrl = $true  # Set this to $true to always use manual URL

# OneDrive integration path
$oneDriveFolder       = "C:\Users\charles\Documents\Newtestfile"
$oneDriveSyncInterval = 300  # Sync every 5 minutes
$lastOneDriveSync     = Get-Date

# === GAME LIST ===
$gameList = @{
    "chrome" = "Google Chrome"
}

# === CREATE FOLDERS AND FILES ===
if (!(Test-Path $logFolder)) {
    New-Item -ItemType Directory -Path $logFolder | Out-Null
    Write-Host "Created local log directory: $logFolder" -ForegroundColor Green
}

if (!(Test-Path $oneDriveFolder)) {
    New-Item -ItemType Directory -Path $oneDriveFolder -Force | Out-Null
    Write-Host "Created OneDrive folder: $oneDriveFolder" -ForegroundColor Green
}

if (!(Test-Path $summaryFile)) {
@"
FPS ARENA 2P Game Launch Summary
==================================
"@ | Out-File -FilePath $summaryFile -Encoding UTF8
}

if (!(Test-Path $csvSummary)) {
    "Date,Total Launches,Computer" | Out-File -FilePath $csvSummary -Encoding UTF8
}

# === INITIALIZE VARIABLES ===
$currentDate   = (Get-Date).ToString("yyyy-MM-dd")
$logFile       = Join-Path $logFolder ("log_" + $currentDate + ".txt")
$dailyCsvFile  = Join-Path $logFolder ("log_" + $currentDate + ".csv")
$loggedProcesses = @()
$scriptStartTime = Get-Date
$lastNgrokCheck = Get-Date

if (!(Test-Path $logFile)) {
    "FPS ARENA 2P Game Log for $currentDate`n=====================================" |
        Out-File -FilePath $logFile -Encoding UTF8
}
if (!(Test-Path $dailyCsvFile)) {
    "Timestamp,Game Name,Computer" | Out-File -FilePath $dailyCsvFile -Encoding UTF8
}

# Initial OneDrive Sync
try {
    Copy-Item $logFile $oneDriveFolder -Force
    Copy-Item $dailyCsvFile $oneDriveFolder -Force
    Copy-Item $summaryFile $oneDriveFolder -Force
    Copy-Item $csvSummary $oneDriveFolder -Force
    Write-Host "Initial sync to OneDrive completed" -ForegroundColor Green
} catch {
    Write-Host "Initial OneDrive sync failed: $($_.Exception.Message)" -ForegroundColor Red
}

# === FUNCTIONS ===
function Sync-ToOneDrive {
    try {
        if (Test-Path $logFile)      { Copy-Item $logFile      $oneDriveFolder -Force }
        if (Test-Path $dailyCsvFile) { Copy-Item $dailyCsvFile $oneDriveFolder -Force }
        if (Test-Path $summaryFile)  { Copy-Item $summaryFile  $oneDriveFolder -Force }
        if (Test-Path $csvSummary)   { Copy-Item $csvSummary   $oneDriveFolder -Force }

        Write-Host "Synced logs to OneDrive" -ForegroundColor DarkGray
        return $true
    } catch {
        Write-Host "OneDrive Sync Error: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}


function Start-GameSession {
    param([string]$GameName, [string]$ProcessName)
    $sessionId = "$ProcessName-$((Get-Date).Ticks)"
    $gameSessions[$sessionId] = @{
        GameName = $GameName
        ProcessName = $ProcessName
        StartTime = Get-Date
        Status = "playing"
    }
    return $sessionId
}

function Stop-GameSession {
    param([string]$SessionId)
    if ($gameSessions.ContainsKey($SessionId)) {
        $session = $gameSessions[$SessionId]
        $session.EndTime = Get-Date
        $duration = ($session.EndTime - $session.StartTime).TotalMinutes
        
        # Categorize based on duration
        if ($duration -ge $minFullGameMinutes) {
            $session.Status = "full_game"
        } elseif ($duration -le $maxErrorGameMinutes) {
            $session.Status = "cancelled" 
        } else {
            $session.Status = "short_session"
        }
        $session.Duration = $duration
        
        # Log enhanced entry
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        $logEntry = "$timestamp | $($session.GameName) | $([math]::Round($duration, 1)) min | $($session.Status)"
        Add-Content -Path $logFile -Value $logEntry
        
        $gameSessions.Remove($SessionId)
    }
}

function Check-StaleSessions {
    foreach ($sessionId in @($gameSessions.Keys)) {
        $session = $gameSessions[$sessionId]
        if (-not (Get-Process -Name $session.ProcessName -ErrorAction SilentlyContinue)) {
            Stop-GameSession -SessionId $sessionId
        }
    }
}

function Invoke-LogRotation {
    param([string]$LogFolder, [int]$MaxFiles)
    try {
        $textFiles = Get-ChildItem -Path $LogFolder -Filter "log_*.txt" |
            Sort-Object CreationTime -Descending
        if ($textFiles.Count -gt $MaxFiles) {
            $textFiles | Select-Object -Skip $MaxFiles |
                ForEach-Object {
                    Remove-Item -Path $_.FullName -Force
                    Write-Host "Removed old log file: $($_.Name)" -ForegroundColor DarkGray
                }
        }

        $csvFiles = Get-ChildItem -Path $LogFolder -Filter "log_*.csv" |
            Sort-Object CreationTime -Descending
        if ($csvFiles.Count -gt $MaxFiles) {
            $csvFiles | Select-Object -Skip $MaxFiles |
                ForEach-Object {
                    Remove-Item -Path $_.FullName -Force
                    Write-Host "Removed old CSV file: $($_.Name)" -ForegroundColor DarkGray
                }
        }

        $oneDriveTextFiles = Get-ChildItem -Path $oneDriveFolder -Filter "log_*.txt" |
            Sort-Object CreationTime -Descending
        if ($oneDriveTextFiles.Count -gt $MaxFiles) {
            $oneDriveTextFiles | Select-Object -Skip $MaxFiles |
                ForEach-Object { Remove-Item -Path $_.FullName -Force }
        }

        $oneDriveCsvFiles = Get-ChildItem -Path $oneDriveFolder -Filter "log_*.csv" |
            Sort-Object CreationTime -Descending
        if ($oneDriveCsvFiles.Count -gt $MaxFiles) {
            $oneDriveCsvFiles | Select-Object -Skip $MaxFiles |
                ForEach-Object { Remove-Item -Path $_.FullName -Force }
        }
    } catch {
        Write-Host "Log rotation error: $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Ensure-DailyTotal {
    param([string]$DateToCheck)
    
    $logFileToCheck = Join-Path $logFolder ("log_" + $DateToCheck + ".txt")
    
    if (Test-Path $logFileToCheck) {
        # Check if this log already has a daily total
        $existingContent = Get-Content $logFileToCheck -Raw
        if ($existingContent -notmatch "Total launches today \($DateToCheck\):") {
            # Count the actual game launches (exclude summary lines and headers)
            $lineCount = (Get-Content $logFileToCheck | Where-Object {
                ($_ -match "$DateToCheck \d{2}:\d{2}:\d{2} \|") -and ($_ -notmatch "^-----")
            }).Count
            
            if ($lineCount -gt 0) {
                # Add the daily total
                $summaryLine = "----- Total launches today ($DateToCheck): $lineCount -----"
                Add-Content -Path $logFileToCheck -Value $summaryLine
                Write-Host "Added daily total for ${DateToCheck}: $lineCount launches" -ForegroundColor Green
                
                # Sync to OneDrive
                try {
                    Copy-Item $logFileToCheck $oneDriveFolder -Force
                    Write-Host "Synced updated log to OneDrive" -ForegroundColor DarkGray
                } catch {
                    Write-Host "OneDrive sync failed: $($_.Exception.Message)" -ForegroundColor Red
                }
            } else {
                Write-Host "No game launches found for $DateToCheck" -ForegroundColor Gray
            }
        } else {
            Write-Host "Daily total already exists for $DateToCheck" -ForegroundColor Gray
        }
    } else {
        Write-Host "No log file found for $DateToCheck" -ForegroundColor Yellow
    }
}

function Stop-Gracefully {
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $runtime   = (New-TimeSpan -Start $scriptStartTime -End (Get-Date)).ToString("hh\:mm\:ss")
    try {
        Ensure-DailyTotal -DateToCheck $currentDate -LogFolder $logFolder
        Add-Content -Path $summaryFile -Value "Script stopped: $timestamp"
        Add-Content -Path $summaryFile -Value "Total runtime: $runtime"
        Add-Content -Path $summaryFile -Value "----------------------------------------"
        Sync-ToOneDrive
    } catch {
        Write-Host "Error during shutdown: $($_.Exception.Message)" -ForegroundColor Red
    }
    Write-Host "`nVR Game Logger stopped." -ForegroundColor Green
    Write-Host "Total runtime: $runtime" -ForegroundColor Gray
    exit
}

function Get-MatchingProcessName {
    param([string]$ProcessName)
    foreach ($key in $gameList.Keys) {
        if ($key.ToLower() -eq $ProcessName.ToLower()) {
            return $key
        }
    }
    return $null
}

function Get-NgrokPublicUrl {
    # If we're forcing manual URL, just return it immediately
    if ($forceManualUrl) {
        Write-Host "Using configured ngrok URL: $ngrokPublicUrl" -ForegroundColor Green
        return $ngrokPublicUrl
    }
    
    try {
        Write-Host "Checking ngrok status..." -ForegroundColor DarkGray
        $response = Invoke-RestMethod -Uri $ngrokApiUrl -TimeoutSec 3
        $tunnels = $response.tunnels
        
        Write-Host "Found $($tunnels.Count) tunnel(s)" -ForegroundColor Gray
        
        foreach ($tunnel in $tunnels) {
            if ($tunnel.proto -eq "https" -and $tunnel.public_url -match "https://.*\.ngrok(-free)?\.(io|app|dev)") {
                Write-Host "? Ngrok HTTPS tunnel found: $($tunnel.public_url)" -ForegroundColor Green
                return $tunnel.public_url
            }
        }
        
        Write-Host "? No active ngrok HTTPS tunnel found" -ForegroundColor Yellow
        Write-Host "?? Using configured URL: $ngrokPublicUrl" -ForegroundColor Yellow
        return $ngrokPublicUrl
    } catch {
        Write-Host "? Ngrok API unavailable, using configured URL: $ngrokPublicUrl" -ForegroundColor Yellow
        return $ngrokPublicUrl
    }
}

function Send-LogsToCentralServer {
    param([string]$ServerUrl)
    
    try {
        Write-Host "Attempting to send logs to central server via ngrok..." -ForegroundColor Yellow
        
        # Prepare log data - ONLY LOG FILES, no CSV or summary
        $logData = @{
            computerId = $computerId
            timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            logFiles = @()
        }

        # Get only log files (exclude summary and CSV files)
        $logFiles = Get-ChildItem -Path $logFolder -Filter "log_*.txt" | Where-Object { $_.Name -notlike "*summary*" }
        
        foreach ($file in $logFiles) {
            # Get just the file content as plain text, not the file object
           $fileContent = Get-Content $file.FullName -Raw
           $logData.logFiles += @{
               fileName = $file.Name
               content = $fileContent  # This should now be just the text content
               date = $file.LastWriteTime.ToString("yyyy-MM-dd")
               fileSize = $file.Length
    }
}

        # Convert to JSON and send
        $jsonData = $logData | ConvertTo-Json -Depth 5
        Write-Host "Sending data to: $ServerUrl" -ForegroundColor Gray
        Write-Host "Payload size: $($jsonData.Length) bytes" -ForegroundColor Gray
        Write-Host "Number of log files: $($logData.logFiles.Count)" -ForegroundColor Gray
       
        $response = Invoke-RestMethod -Uri $ServerUrl -Method Post `
            -Body $jsonData -ContentType "application/json" -TimeoutSec 10
       
        Write-Host "? Logs sent to central server successfully! Files sent: $($logData.logFiles.Count)" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "? Failed to send logs to central server: $($_.Exception.Message)" -ForegroundColor Red
        if ($_.Exception.Response) {
            Write-Host "HTTP Status: $($_.Exception.Response.StatusCode)" -ForegroundColor Red
            Write-Host "Response: $($_.Exception.Message)" -ForegroundColor Red
        }
        return $false
    }
}

function Sync-AllLogsToCentralServer {
    param([string]$ServerUrl)
    
    try {
        Write-Host "Starting historical sync to central server via ngrok..." -ForegroundColor Yellow
        
        # Send all historical log files (only .txt files, no CSV or summary)
        $allLogFiles = Get-ChildItem -Path $logFolder -Filter "log_*.txt" | Where-Object { $_.Name -notlike "*summary*" }
        Write-Host "Found $($allLogFiles.Count) historical log files to sync" -ForegroundColor Gray
        
        $successCount = 0
        foreach ($file in $allLogFiles) {
            try {
                $fileData = @{
                    computerId = $computerId
                    timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
                    fileType = "log"
                    fileName = $file.Name
                    content = (Get-Content $file.FullName -Raw)
                    date = $file.LastWriteTime.ToString("yyyy-MM-dd")
                }
               
                $jsonData = $fileData | ConvertTo-Json
                Invoke-RestMethod -Uri "$ServerUrl/upload" -Method Post `
                    -Body $jsonData -ContentType "application/json" -TimeoutSec 10
                Write-Host "Synced: $($file.Name)" -ForegroundColor DarkGray
                $successCount++
            } catch {
                Write-Host "Failed to sync: $($file.Name) - $($_.Exception.Message)" -ForegroundColor Red
            }
        }
       
        Write-Host "? Historical logs sync completed: $successCount/$($allLogFiles.Count) files" -ForegroundColor Green
    } catch {
        Write-Host "? Historical sync failed: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# === INITIAL SETUP ===
Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action { Stop-Gracefully } | Out-Null
Invoke-LogRotation -LogFolder $logFolder -MaxFiles $maxLogFiles

Write-Host "Checking previous day's log for missing daily total..." -ForegroundColor Cyan
$yesterday = (Get-Date).AddDays(-1).ToString("yyyy-MM-dd")
Ensure-DailyTotal -DateToCheck $yesterday -LogFolder $logFolder

Write-Host "VR Game Logger started. Monitoring games..." -ForegroundColor Green
Write-Host "Computer ID: $computerId" -ForegroundColor Cyan
Write-Host "Using manual ngrok URL: $centralServerUrl" -ForegroundColor Green
Write-Host "Press Ctrl+C to stop logging gracefully" -ForegroundColor Gray

# Test central server connection on startup
if ($centralServerUrl) {
    try {
        Write-Host "Testing central server connection via ngrok..." -ForegroundColor Yellow
        $testResult = Send-LogsToCentralServer -ServerUrl $centralServerUrl
        if ($testResult) {
            Write-Host "? Central server connection test passed!" -ForegroundColor Green
        } else {
            Write-Host "?? Central server connection test failed, will retry later" -ForegroundColor Yellow
        }
    } catch {
        Write-Host "?? Central server connection test failed: $($_.Exception.Message)" -ForegroundColor Yellow
    }
} else {
    Write-Host "? Central server sync disabled - no ngrok URL available" -ForegroundColor Red
}

# === MAIN LOOP ===
try {
    Write-Host "Press 'S' for a quick summary of today's logged games." -ForegroundColor Yellow
    Write-Host "Press 'C' to force sync to central server." -ForegroundColor Yellow
    Write-Host "Press 'N' to refresh ngrok connection." -ForegroundColor Yellow
    
    while ($true) {
        $today = Get-Date -Format "yyyy-MM-dd"

        # Keyboard input check
        if ($Host.UI.RawUI.KeyAvailable) {
            $key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
            if ($key.Character -in 's','S') {
                $launchCount = 0
                if (Test-Path $logFile) {
                    $launchCount = (Get-Content $logFile | Where-Object {
                        ($_ -match "$today \d{2}:\d{2}:\d{2} \|") -and ($_ -notmatch "^-----")
                    }).Count
                }
                $summaryTime = Get-Date -Format "HH:mm:ss"
                $summaryMessage = "[$summaryTime] TODAY'S SUMMARY: $launchCount game launch(es) logged so far."
                Write-Host "`n$summaryMessage" -ForegroundColor Magenta
                Write-Host "Press 'S' for another summary." -ForegroundColor Yellow
                Add-Content -Path $logFile -Value "----- $summaryMessage -----"
            }
            elseif ($key.Character -in 'c','C') {
                Write-Host "`nManual central server sync triggered..." -ForegroundColor Yellow
                if ($centralServerUrl) {
                    Send-LogsToCentralServer -ServerUrl $centralServerUrl
                } else {
                    Write-Host "? No ngrok connection available. Press 'N' to refresh." -ForegroundColor Red
                }
            }
            elseif ($key.Character -in 'n','N') {
                Write-Host "`nRefreshing ngrok connection..." -ForegroundColor Yellow
                if ($forceManualUrl) {
                    Write-Host "Using configured ngrok URL: $centralServerUrl" -ForegroundColor Green
                } else {
                    $ngrokPublicUrl = Get-NgrokPublicUrl
                    if ($ngrokPublicUrl) {
                        $centralServerUrl = "$ngrokPublicUrl/api/logs"
                        Write-Host "? Central Server URL: $centralServerUrl" -ForegroundColor Green
                    } else {
                        $centralServerUrl = $null
                        Write-Host "? No ngrok tunnel available" -ForegroundColor Red
                    }
                }
            }
        }

        # Daily rollover check
        if ($today -ne $currentDate) {
            try {
                Ensure-DailyTotal -DateToCheck $currentDate -LogFolder $logFolder
                $lineCount = (Get-Content $logFile | Where-Object {
                    ($_ -match "$currentDate \d{2}:\d{2}:\d{2} \|") -and ($_ -notmatch "^-----")
                }).Count
                $summaryLine = "$currentDate | Total launches: $lineCount"
                $existingContent = Get-Content $summaryFile -Raw
                if ($existingContent -notmatch "=== Daily Summary for $currentDate ===") {
                    Add-Content -Path $summaryFile -Value "`n=== Daily Summary for $currentDate ==="
                    Add-Content -Path $summaryFile -Value $summaryLine
                }
                $existingData = Import-Csv $csvSummary -ErrorAction SilentlyContinue
                $dateExists = $existingData | Where-Object {
                    $_.Date -eq $currentDate -and $_.Computer -eq $computerName
                }
                if (-not $dateExists) {
                    "$currentDate,$lineCount,$computerName" |
                        Out-File -FilePath $csvSummary -Append -Encoding UTF8
                }
                Sync-ToOneDrive | Out-Null
            } catch {
                Write-Host "Error creating daily summary: $($_.Exception.Message)" -ForegroundColor Red
            }

            # Prepare new day
            $currentDate   = $today
            $logFile       = Join-Path $logFolder ("log_" + $currentDate + ".txt")
            $dailyCsvFile  = Join-Path $logFolder ("log_" + $currentDate + ".csv")
            $loggedProcesses = @()

            "FPS ARENA 2P Game Log for $currentDate`n=====================================" |
                Out-File -FilePath $logFile -Encoding UTF8
            "Timestamp,Game Name,Computer" | Out-File -FilePath $dailyCsvFile -Encoding UTF8

            Invoke-LogRotation -LogFolder $logFolder -MaxFiles $maxLogFiles
        }

        # OneDrive sync check
        if ((New-TimeSpan -Start $lastOneDriveSync -End (Get-Date)).TotalSeconds -ge $oneDriveSyncInterval) {
            Write-Host "Syncing to OneDrive..." -ForegroundColor DarkGray
            Sync-ToOneDrive | Out-Null
            $lastOneDriveSync = Get-Date
        }

        # Ngrok status check - SKIPPED since we're using manual URL
        if ((New-TimeSpan -Start $lastNgrokCheck -End (Get-Date)).TotalSeconds -ge $ngrokCheckInterval) {
            # We're using manual URL, so no need to check ngrok status
            $lastNgrokCheck = Get-Date
        }

        # Central Server sync check
        if ($centralServerUrl -and (New-TimeSpan -Start $lastCentralSync -End (Get-Date)).TotalSeconds -ge $centralSyncInterval) {
            Write-Host "Syncing to central server via ngrok..." -ForegroundColor DarkGray
            Send-LogsToCentralServer -ServerUrl $centralServerUrl | Out-Null
            $lastCentralSync = Get-Date
        }

        # Check processes
        $processes = Get-Process | Select-Object -ExpandProperty ProcessName
        foreach ($proc in $processes) {
            $matchingKey = Get-MatchingProcessName $proc
            if ($matchingKey -and $loggedProcesses -notcontains $matchingKey) {
                $timestamp    = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                $friendlyName = $gameList[$matchingKey]
                Add-Content -Path $logFile -Value "$timestamp | $friendlyName"
                "$timestamp,$friendlyName,$computerName" |
                    Out-File -FilePath $dailyCsvFile -Append -Encoding UTF8
                $loggedProcesses += $matchingKey
                Write-Host "Logged: $friendlyName" -ForegroundColor Cyan
            }
        }

        # === ADD THIS TO YOUR MAIN LOOP ===


            $currentProcesses = Get-Process | Select-Object -ExpandProperty ProcessName
               foreach ($proc in $currentProcesses) {
                 $matchingKey = Get-MatchingProcessName $proc
                 if ($matchingKey -and $loggedProcesses -notcontains $matchingKey) {
        # Start tracking this game session
                  $sessionId = Start-GameSession -GameName $gameList[$matchingKey] -ProcessName $matchingKey
                  $loggedProcesses += $matchingKey
                  Write-Host "?? Started tracking: $($gameList[$matchingKey])" -ForegroundColor Cyan
               }
            }

# Check for ended games and close their sessions
           Check-StaleSessions


        # Remove closed processes
        $loggedProcesses = $loggedProcesses | Where-Object {
            Get-Process -Name $_ -ErrorAction SilentlyContinue
        }

        Start-Sleep -Seconds $checkInterval
    }
} catch {
    Write-Host "Unexpected error: $($_.Exception.Message)" -ForegroundColor Red
    Stop-Gracefully
}









