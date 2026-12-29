param(
    [Parameter(Mandatory = $false)]
    [string]$RepoUrl = ""
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "  Leaflow 自用加固版 - 一键推送触发云端 IPA 编译打包" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

if ([string]::IsNullOrWhiteSpace($RepoUrl)) {
    Write-Host ""
    Write-Host "请先在 GitHub 创建一个新仓库（建议创建空仓库，不要勾选 README/gitignore）：" -ForegroundColor Yellow
    Write-Host "  https://github.com/new" -ForegroundColor Green
    Write-Host "  提示：Public（公开）仓库使用 GitHub Actions macos-26 完全免费不限时长；"
    Write-Host "        Private（私有）仓库会消耗账号每月的免费 Actions 分钟额度（macOS 为 10 倍倍率）。"
    Write-Host ""
    $RepoUrl = Read-Host "请粘贴你的 GitHub 仓库地址 (例如 https://github.com/你的用户名/Leaflow.git)"
}

$RepoUrl = $RepoUrl.Trim()
if ([string]::IsNullOrWhiteSpace($RepoUrl)) {
    Write-Error "未提供仓库地址，已取消。"
    exit 1
}

$gitUser = git config user.name
$gitEmail = git config user.email
if ([string]::IsNullOrWhiteSpace($gitUser)) {
    git config user.name "Leaflow Builder"
}
if ([string]::IsNullOrWhiteSpace($gitEmail)) {
    git config user.email "builder@users.noreply.github.com"
}

git add -A
$status = git status --porcelain
if (-not [string]::IsNullOrWhiteSpace($status)) {
    git commit -m "chore: security hardening and GitHub Actions macOS 26 IPA build workflow"
}

$existingRemote = git remote
if ($existingRemote -contains "origin") {
    git remote set-url origin $RepoUrl
} else {
    git remote add origin $RepoUrl
}

Write-Host "`n正在推送到 $RepoUrl (分支: main) ..." -ForegroundColor Cyan
git push -u origin main --force

$webUrl = $RepoUrl -replace '\.git$', ''
Write-Host "`n推送成功！GitHub Actions 已自动开始编译打包 IPA！" -ForegroundColor Green
Write-Host "  1. 查看实时编译进度： $webUrl/actions" -ForegroundColor Yellow
Write-Host "  2. 下载编译好的 IPA： $webUrl/releases （首次约需 20~25 分钟，后续命中缓存仅需约 2 分钟）" -ForegroundColor Yellow
