Import-Module posh-git, cd-extras, Get-ChildItemColor
Set-PSReadLineOption -BellStyle None
Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
$developmentWorkspace = @("$HOME/git")
$cde.CD_PATH = $developmentWorkspace

. "$HOME/.config/shell/clone.ps1"

function cws { Set-Location "$($developmentWorkspace.Get(0))" }

function rimraf {
  $paths = [string[]]$args

  Remove-Item -Force -Recurse $paths
}

function myip { Invoke-RestMethod -Uri 'https://api.ipify.org' }
function myip6 { Invoke-RestMethod -Uri 'https://api6.ipify.org' }

function DotEnv {
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
  param(
    [string] $localEnvFile = "$PWD\.env"
  )

  Write-Host "Loading environment variables from $localEnvFile"

  #return if no env file
  if ([System.IO.File]::Exists($localEnvFile) -eq $false) {
    Write-Verbose "No .env file"
    return
  }

  #read the local env file
  $content = Get-Content $localEnvFile -ErrorAction Stop
  Write-Verbose "Parsed .env file"

  #load the content to environment
  foreach ($line in $content) {

    if ([string]::IsNullOrWhiteSpace($line)) {
      Write-Verbose "Skipping empty line"
      continue
    }

    #ignore comments
    if ($line.StartsWith("#")) {
      Write-Verbose "Skipping comment: $line"
      continue
    }

    #get the operator
    if ($line -like "*:=*") {
      Write-Verbose "Prefix"
      $kvp = $line -split ":=", 2
      $key = $kvp[0].Trim()
      $value = ("{0}" + [IO.Path]::PathSeparator + "{1}") -f $kvp[1].Trim(), [System.Environment]::GetEnvironmentVariable($key)
    } elseif ($line -like "*=:*") {
      Write-Verbose "Suffix"
      $kvp = $line -split "=:", 2
      $key = $kvp[0].Trim()
      $value = ("{1}" + [IO.Path]::PathSeparator + "{0}") -f $kvp[1].Trim(), [System.Environment]::GetEnvironmentVariable($key)
    } else {
      Write-Verbose "Assign"
      $kvp = $line -split "=", 2
      $key = $kvp[0].Trim()
      $value = $kvp[1].Trim()
    }

    Write-Verbose "$key=$value"

    if ($PSCmdlet.ShouldProcess("environment variable $key", "set value $value")) {
      [Environment]::SetEnvironmentVariable($key, $value, "Process") | Out-Null
    }
  }
}

Set-Alias ls Get-ChildItemColorFormatWide -Option AllScope
Set-Alias l ls -Option AllScope
Set-Alias ll Get-ChildItemColor -Option AllScope
Set-Alias dir ll -Option AllScope
Set-Alias d docker
Set-Alias g git
Set-Alias vim nvim
Set-Alias vi nvim
function dc { docker compose @args }
function cc { claude --dangerously-skip-permissions @args }
function cx { codex --dangerously-bypass-approvals-and-sandbox @args }
