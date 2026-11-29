[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Pester binds shared image data in separate scopes.')]
param(
    [string] $Namespace, [string] $Name, [string] $Variant,
    [string] $Context, [string] $Image, [string] $Os,
    [AllowEmptyCollection()] [string[]] $DockerRunArguments
)

BeforeAll {
    . (Join-Path $PSScriptRoot '../.jenkins/Docker.ps1')
}

Describe "Unity Hub compatibility [$Os, $Image]" {
    It 'provides Unity Hub 3.22.6' {
        $command = if ($Os -eq 'windows') {
            @('powershell', '-NoProfile', '-Command', '(Get-Item "C:/Program Files/Unity Hub/Unity Hub.real.exe").VersionInfo.FileVersion')
        } else { @('dpkg-query', '-W', '-f=${Version}', 'unityhub') }
        $result = Get-DockerCommandResult -Context $Context -Arguments (@('run', '--rm', $Image) + $command)
        $result.ExitCode | Should -Be 0 -Because ($result.Output | Out-String)
        ($result.Output | Out-String).Trim() | Should -BeExactly '3.22.6'
    }

    It 'runs the bundled Unity CLI by its explicit path' {
        $cli = if ($Os -eq 'windows') { 'C:/Program Files/Unity Hub/resources/unity.exe' } else { '/usr/lib/unityhub/resources/unity' }
        $result = Get-DockerCommandResult -Context $Context -Arguments @('run', '--rm', $Image, $cli, '--help')
        $result.ExitCode | Should -Be 0 -Because ($result.Output | Out-String)
        ($result.Output | Out-String) | Should -Match '(?i)license'
    }

    It 'installs a fresh Editor and adds WebGL through Hub headless commands' {
        $container = "unity-hub-$([guid]::NewGuid().ToString('N'))"
        $keeper = if ($Os -eq 'windows') { 'cmd.exe' } else { 'cat' }
        $fixture = if ($Os -eq 'windows') { 'C:/hub-smoke.py' } else { '/hub-smoke.py' }
        $python = if ($Os -eq 'windows') { 'python' } else { 'python3' }
        try {
            # Omit shared editor mounts so a cache cannot mask installer regressions.
            Invoke-Docker -Context $Context -Arguments @('run', '--detach', '--interactive', '--no-healthcheck', '--name', $container, $Image, $keeper)
            Invoke-Docker -Context $Context -Arguments @('cp', (Join-Path $PSScriptRoot 'HubFixtures/smoke.py'), "${container}:$fixture")
            Invoke-Docker -Context $Context -Arguments @('exec', $container, $python, '-u', $fixture)
        } finally {
            Get-DockerCommandResult -Context $Context -Arguments @('rm', '--force', '--volumes', $container) | Out-Null
        }
    }
}
