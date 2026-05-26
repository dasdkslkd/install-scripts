#requires -Version 5.1
<#
.SYNOPSIS
    Windows 一键安装最新版 Go
.DESCRIPTION
    自动获取 Go 最新稳定版，下载并解压到指定目录，自动配置 GOROOT 与 PATH。
.PARAMETER InstallDir
    安装目录，默认为 C:\Program Files\Go
.PARAMETER UserScope
    设置用户级环境变量（无需管理员），否则为系统级（需要管理员权限）
.EXAMPLE
    .\install-go.ps1 -InstallDir "D:\Go" -UserScope
#>
param(
    [string]$InstallDir = "C:\Program Files\Go",
    [switch]$UserScope
)

$ErrorActionPreference = "Stop"

# 颜色输出函数
function Write-Info($msg)  { Write-Host "[INFO]  $msg" -ForegroundColor Cyan }
function Write-Ok($msg)    { Write-Host "[OK]    $msg" -ForegroundColor Green }
function Write-Warn($msg)  { Write-Host "[WARN]  $msg" -ForegroundColor Yellow }
function Write-Err($msg)   { Write-Host "[ERROR] $msg" -ForegroundColor Red }

# 检查管理员权限
function Test-Admin {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not $UserScope -and -not (Test-Admin)) {
    Write-Err "设置系统级环境变量需要管理员权限。请以管理员身份运行 PowerShell，或添加 -UserScope 参数。"
    exit 1
}

# 获取最新版本信息
Write-Info "正在查询 Go 最新稳定版..."
try {
    $releases = Invoke-RestMethod -Uri "https://go.dev/dl/?mode=json" -TimeoutSec 30
    $latest = $releases | Where-Object { $_.stable -eq $true } | Select-Object -First 1
    if (-not $latest) {
        $latest = $releases | Select-Object -First 1
    }
    $version = $latest.version  # e.g. go1.24.1
    Write-Ok "最新版本: $version"
} catch {
    Write-Err "获取版本信息失败: $_"
    exit 1
}

# 检查是否已安装相同版本
$existingGo = Get-Command "go" -ErrorAction SilentlyContinue
if ($existingGo) {
    try {
        $currentVersion = & go version 2>$null
        if ($currentVersion -match [regex]::Escape($version)) {
            Write-Warn "检测到已安装相同版本 ($version)，跳过安装。"
            exit 0
        } else {
            Write-Warn "检测到已安装其他版本: $currentVersion"
        }
    } catch {}
}

# 构造下载链接
$arch = "amd64"
$fileName = "$version.windows-$arch.zip"
$downloadUrl = "https://go.dev/dl/$fileName"
$tempZip = Join-Path $env:TEMP $fileName
$tempExtract = Join-Path $env:TEMP "go-temp-$([Guid]::NewGuid().ToString().Substring(0,8))"

# 下载
Write-Info "正在下载 $fileName ..."
try {
    Invoke-WebRequest -Uri $downloadUrl -OutFile $tempZip -UseBasicParsing -TimeoutSec 120
    Write-Ok "下载完成: $tempZip"
} catch {
    Write-Err "下载失败: $_"
    exit 1
}

# 清理旧目录 / 创建目录
if (Test-Path $InstallDir) {
    Write-Warn "目标目录已存在，正在清理旧文件: $InstallDir"
    Remove-Item -Path $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
}
$null = New-Item -ItemType Directory -Path $InstallDir -Force

# 解压
Write-Info "正在解压到 $InstallDir ..."
try {
    Expand-Archive -Path $tempZip -DestinationPath $tempExtract -Force
    
    # zip 内顶层是 go/ 目录，需要把内容移到 InstallDir
    $innerGo = Join-Path $tempExtract "go"
    if (-not (Test-Path $innerGo)) {
        throw "解压后未找到 go 目录"
    }
    
    Get-ChildItem -Path $innerGo | Move-Item -Destination $InstallDir -Force
    Write-Ok "解压完成"
} catch {
    Write-Err "解压失败: $_"
    exit 1
} finally {
    # 清理临时文件
    Remove-Item -Path $tempZip -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $tempExtract -Recurse -Force -ErrorAction SilentlyContinue
}

# 配置环境变量
$scope = if ($UserScope) { "User" } else { "Machine" }
Write-Info "正在配置环境变量 ($scope) ..."

# 设置 GOROOT
[Environment]::SetEnvironmentVariable("GOROOT", $InstallDir, $scope)

# 更新 PATH（去重）
$binPath = Join-Path $InstallDir "bin"
$currentPath = [Environment]::GetEnvironmentVariable("Path", $scope)
$pathParts = $currentPath -split ";" | Where-Object { $_ -and $_ -ne $binPath } | Select-Object -Unique
$newPath = ($pathParts + $binPath) -join ";"
[Environment]::SetEnvironmentVariable("Path", $newPath, $scope)

# 同步到当前会话
$env:GOROOT = $InstallDir
$env:Path = ($env:Path -split ";" | Where-Object { $_ -and $_ -ne $binPath } | Select-Object -Unique) -join ";"
$env:Path += ";$binPath"

Write-Ok "环境变量已更新"

# 验证
Write-Info "正在验证安装 ..."
try {
    $verify = & "$binPath\go.exe" version 2>$null
    if ($verify) {
        Write-Ok "安装成功: $verify"
        Write-Host ""
        Write-Host "  GOROOT: $InstallDir" -ForegroundColor Gray
        Write-Host "  BIN:    $binPath" -ForegroundColor Gray
        Write-Host ""
        Write-Host "请重新打开终端使环境变量完全生效（或重启 IDE）。" -ForegroundColor Yellow
    } else {
        throw "无法获取版本信息"
    }
} catch {
    Write-Err "验证失败: $_"
    exit 1
}