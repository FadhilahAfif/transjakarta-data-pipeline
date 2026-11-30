param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'config.neon.json'),
    [ValidatePattern('^([01]\d|2[0-3]):[0-5]\d$')][string]$DailyTime = '05:00',
    [switch]$Register
)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$pythonPath = Join-Path $projectRoot '.venv\Scripts\python.exe'
$runnerPath = Join-Path $projectRoot 'runner.py'
$configFullPath = (Resolve-Path -LiteralPath $ConfigPath).Path
foreach ($filePath in @($pythonPath, $runnerPath)) {
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) { throw "File tidak ditemukan: $filePath" }
}
if ((Get-TimeZone).Id -ne 'SE Asia Standard Time') {
    throw 'Jadwal memakai WIB. Sesuaikan zona waktu Windows ke SE Asia Standard Time terlebih dahulu.'
}
$cfg = Get-Content -LiteralPath $configFullPath -Raw | ConvertFrom-Json
if ($cfg.host -notmatch '^ep-broad-block-az8gej2n(-pooler)?\.c-3\.ap-southeast-1\.aws\.neon\.tech$' -or
    $cfg.dbname -ne 'transjakarta_oltp' -or $cfg.expected_rows -ne 189500) {
    throw 'Scheduler produksi membutuhkan konfigurasi endpoint utama Transjakarta yang sesuai.'
}
$taskName = 'Transjakarta_E2E_Pipeline_M5'
$taskArguments = '"{0}" --config "{1}" --mode scheduled --engine direct' -f $runnerPath, $configFullPath
$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$escape = { param([string]$value) [System.Security.SecurityElement]::Escape($value) }
$startAt = [datetime]::Today.Add([timespan]::Parse($DailyTime))
if ($startAt -le (Get-Date)) { $startAt = $startAt.AddDays(1) }
$boundary = $startAt.ToString('yyyy-MM-ddTHH:mm:ss')
$commandXml = & $escape $pythonPath
$argumentsXml = & $escape $taskArguments
$workingXml = & $escape $projectRoot
$xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
 <RegistrationInfo><Description>Pipeline Transjakarta M5; daily $DailyTime WIB; requires user login and internet.</Description></RegistrationInfo>
 <Triggers><CalendarTrigger><StartBoundary>$boundary</StartBoundary><Enabled>true</Enabled><ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger></Triggers>
 <Principals><Principal id="Author"><UserId>$identity</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
 <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><StartWhenAvailable>true</StartWhenAvailable><WakeToRun>true</WakeToRun><Enabled>true</Enabled><ExecutionTimeLimit>PT2H</ExecutionTimeLimit></Settings>
 <Actions Context="Author"><Exec><Command>$commandXml</Command><Arguments>$argumentsXml</Arguments><WorkingDirectory>$workingXml</WorkingDirectory></Exec></Actions>
</Task>
"@
$evidencePath = Join-Path $projectRoot 'evidence\scheduler'
New-Item -ItemType Directory -Force -Path $evidencePath | Out-Null
$xmlPath = Join-Path $evidencePath 'daily_pipeline.xml'
$xml | Set-Content -LiteralPath $xmlPath -Encoding Unicode
if ($Register) {
    $previous = & schtasks.exe /Query /TN $taskName /XML 2>$null
    if ($LASTEXITCODE -eq 0) {
        $previous | Set-Content -LiteralPath (Join-Path $evidencePath ('previous_task_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.xml')) -Encoding Unicode
    }
    $registration = & schtasks.exe /Create /TN $taskName /XML $xmlPath /F 2>&1
    $registration | Set-Content -LiteralPath (Join-Path $evidencePath 'registration.txt') -Encoding UTF8
    if ($LASTEXITCODE -ne 0) { throw "Pendaftaran scheduler gagal: $registration" }
    & schtasks.exe /Query /TN $taskName /V /FO LIST |
        Set-Content -LiteralPath (Join-Path $evidencePath 'registered_task.txt') -Encoding UTF8
    Write-Output "Terdaftar: $taskName, harian $DailyTime WIB."
} else {
    Write-Output "Definisi diekspor. Jalankan dengan -Register untuk mendaftarkan $taskName, harian $DailyTime WIB."
}
