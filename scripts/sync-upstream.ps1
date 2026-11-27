# Keep this fork in sync with its upstream, through the API GitHub's
# "Sync fork" button uses: POST /repos/{owner}/{repo}/merge-upstream.
#
#   $env:GH_TOKEN = '<token>'
#   ./scripts/sync-upstream.ps1
#
# Exit codes: 0 already current or merged, 1 conflict or request failure.

param(
    [string]$Repo = 'Ximingyue200/plugin-dns01',
    [string]$Branch = 'main',
    [string]$Token = $env:GH_TOKEN
)

$ErrorActionPreference = 'Stop'

if (-not $Token) {
    Write-Error 'GH_TOKEN is not set; a token with the repo scope is required.'
    exit 1
}

$body = @{ branch = $Branch } | ConvertTo-Json -Compress
$tmp = Join-Path $env:TEMP ('merge-upstream-' + [guid]::NewGuid().ToString('N') + '.json')
[System.IO.File]::WriteAllText($tmp, $body, (New-Object System.Text.UTF8Encoding($false)))

$raw = & curl.exe -s -m 60 -w "`n%{http_code}" -X POST `
    -H "Authorization: token $Token" `
    -H 'User-Agent: sync-upstream' `
    -H 'Accept: application/vnd.github+json' `
    -H 'Content-Type: application/json' `
    --data-binary "@$tmp" `
    "https://api.github.com/repos/$Repo/merge-upstream"

$lines = $raw -split "`n"
$status = [int]$lines[-1]
$json = ($lines[0..($lines.Length - 2)] -join "`n").Trim()

switch ($status) {
    200 {
        $r = $json | ConvertFrom-Json
        Write-Host "merged: $($r.merge_type) -> $($r.base_branch) ($($r.message))"
        exit 0
    }
    204 {
        Write-Host 'already up to date'
        exit 0
    }
    409 {
        Write-Host "conflict: $json"
        exit 1
    }
    default {
        Write-Host "failed (HTTP $status): $json"
        exit 1
    }
}
