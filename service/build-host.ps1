$ErrorActionPreference = 'Stop'
$serviceDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$source = Join-Path $serviceDir 'AntidpiServiceHost.cs'
$output = Join-Path $serviceDir 'AntidpiServiceHost.exe'

Add-Type -Path $source -OutputType WindowsApplication -OutputAssembly $output -ReferencedAssemblies @('System.dll','System.ServiceProcess.dll')
Write-Output "Built $output"
