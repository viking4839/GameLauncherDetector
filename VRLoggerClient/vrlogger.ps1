# VR Game Launch Logger Script (FINAL + OneDrive Integration + Central Server)
# ===============================

# === CONFIGURATION ===
$logFolder       = "C:\Users\charles\Documents\WEB DATA PROJECT\vrlogger"
$summaryFile     = Join-Path $logFolder "Summary.txt"
$csvSummary      = Join-Path $logFolder "Summary.csv"
$checkInterval   = 5
$maxLogFiles     = 200
$computerName    = $env:COMPUTERNAME

# Central Server Configuration
$centralSyncInterval = 300  # Sync every 5 minutes
$lastCentralSync = Get-Date
$duckDnsDomain = "localhost"
$duckDnsPort = "8080"
$centralServerUrl = "http://charlesmacharia23.duckdns.org:8080/api/logs"  # FIXED URL
$computerId = $env:COMPUTERNAME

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

function Send-LogsToCentralServer {
    try {
        Write-Host "Attempting to send logs to central server..." -ForegroundColor Yellow
        
        # Prepare log data - ONLY LOG FILES, no CSV or summary
        $logData = @{
            computerId = $computerId
            timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            logFiles = @()
        }

        # Get only log files (exclude summary and CSV files)
        $logFiles = Get-ChildItem -Path $logFolder -Filter "log_*.txt" | Where-Object { $_.Name -notlike "*summary*" }
        
        foreach ($file in $logFiles) {
            $fileContent = Get-Content $file.FullName -Raw
            $logData.logFiles += @{
                fileName = $file.Name
                content = $fileContent
                date = $file.LastWriteTime.ToString("yyyy-MM-dd")
                fileSize = $file.Length
            }
        }

        # Convert to JSON and send
        $jsonData = $logData | ConvertTo-Json -Depth 5
        Write-Host "Sending data to: $centralServerUrl" -ForegroundColor Gray
        Write-Host "Payload size: $($jsonData.Length) bytes" -ForegroundColor Gray
       
        $response = Invoke-RestMethod -Uri $centralServerUrl -Method Post `
            -Body $jsonData -ContentType "application/json" -TimeoutSec 10
       
        Write-Host "✅ Logs sent to central server successfully! Files sent: $($logData.logFiles.Count)" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "❌ Failed to send logs to central server: $($_.Exception.Message)" -ForegroundColor Red
        if ($_.Exception.Response) {
            Write-Host "HTTP Status: $($_.Exception.Response.StatusCode)" -ForegroundColor Red
        }
        return $false
    }
}

function Sync-AllLogsToCentralServer {
    try {
        Write-Host "Starting historical sync to central server..." -ForegroundColor Yellow
        
        # Send all historical log files (only .txt files, no CSV or summary)
        $allLogFiles = Get-ChildItem -Path $logFolder -Filter "log_*.txt" | Where-Object { $_.Name -notlike "*summary*" }
        Write-Host "Found $($allLogFiles.Count) historical log files to sync" -ForegroundColor Gray
        
        foreach ($file in $allLogFiles) {
            $fileData = @{
                computerId = $computerId
                timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
                fileType = "log"
                fileName = $file.Name
                content = (Get-Content $file.FullName -Raw)
                date = $file.LastWriteTime.ToString("yyyy-MM-dd")
            }
           
            $jsonData = $fileData | ConvertTo-Json
            Invoke-RestMethod -Uri "$centralServerUrl/upload" -Method Post `
                -Body $jsonData -ContentType "application/json" -TimeoutSec 10
            Write-Host "Synced: $($file.Name)" -ForegroundColor DarkGray
        }
       
        Write-Host "✅ All historical logs synced to central server" -ForegroundColor Green
    } catch {
        Write-Host "❌ Historical sync failed: $($_.Exception.Message)" -ForegroundColor Red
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
Write-Host "Central Server: $centralServerUrl" -ForegroundColor Cyan
Write-Host "Press Ctrl+C to stop logging gracefully" -ForegroundColor Gray

# Test central server connection on startup
try {
    Write-Host "Testing central server connection..." -ForegroundColor Yellow
    $testResult = Send-LogsToCentralServer
    if ($testResult) {
        Write-Host "✅ Central server connection test passed!" -ForegroundColor Green
    } else {
        Write-Host "⚠️ Central server connection test failed, will retry later" -ForegroundColor Yellow
    }
} catch {
    Write-Host "⚠️ Central server connection test failed: $($_.Exception.Message)" -ForegroundColor Yellow
}

# === MAIN LOOP ===
try {
    Write-Host "Press 'S' for a quick summary of today's logged games." -ForegroundColor Yellow
    Write-Host "Press 'C' to force sync to central server." -ForegroundColor Yellow
    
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
                Send-LogsToCentralServer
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

        # Central Server sync check - FIXED: This was outside the loop!
        if ((New-TimeSpan -Start $lastCentralSync -End (Get-Date)).TotalSeconds -ge $centralSyncInterval) {
            Write-Host "Syncing to central server..." -ForegroundColor DarkGray
            Send-LogsToCentralServer | Out-Null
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
