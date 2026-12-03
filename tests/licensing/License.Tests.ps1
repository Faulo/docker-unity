[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Pester supplies the shared image contract.')]
param(
    [string] $Namespace, [string] $Name, [string] $Variant,
    [string] $Context, [string] $Image, [string] $Os,
    [AllowEmptyCollection()] [string[]] $DockerRunArguments
)

BeforeAll {
    . (Join-Path $PSScriptRoot '../../.jenkins/Docker.ps1')
}

Describe "Headless licensing [$Os, $Image]" {
    It 'installs the slothsoft/unity 3.x authentication backend on both platforms' {
        $autoload = if ($Os -eq 'windows') { 'C:/unity/vendor/autoload.php' } else { '/unity/vendor/autoload.php' }
        $code = 'require ' + "'$autoload';" + ' echo json_encode(["version" => Composer\InstalledVersions::getVersion("slothsoft/unity"), "constraint" => json_decode(file_get_contents(getenv("COMPOSER")), true)["require"]["slothsoft/unity"]]);'
        $result = Get-DockerCommandResult -Context $Context -Arguments @('run', '--rm', $Image, 'php', '-r', $code)
        $result.ExitCode | Should -Be 0 -Because ($result.Output | Out-String)
        $package = $result.Output | Out-String | ConvertFrom-Json
        [version] $package.version | Should -BeGreaterOrEqual ([version] '3.0.0')
        [version] $package.version | Should -BeLessThan ([version] '4.0.0')
        $configured = ((Get-Content (Join-Path $PSScriptRoot '../../.env') | Where-Object { $_ -like 'SLOTHSOFT_UNITY_VERSION=*' }) -split '=', 2)[1]
        $package.constraint | Should -BeExactly $configured
    }

    It 'provides an isolated unlocked keyring for every native invocation and cleans it up' -Skip:($Os -ne 'linux') {
        $container = "unity-keyring-$([guid]::NewGuid().ToString('N'))"
        try {
            Invoke-Docker -Context $Context -Arguments @('run', '--detach', '--interactive', '--init', '--no-healthcheck', '--name', $container, $Image, 'cat')
            Invoke-Docker -Context $Context -Arguments @('cp', (Join-Path $PSScriptRoot 'keyring.py'), "${container}:/keyring.py")
            $result = Get-DockerCommandResult -Context $Context -Arguments @('exec', $container, 'python3', '-u', '/keyring.py', 'exercise')
            $result.ExitCode | Should -Be 0 -Because ($result.Output | Out-String)
        } finally {
            Get-DockerCommandResult -Context $Context -Arguments @('rm', '--force', '--volumes', $container) | Out-Null
        }
    }

    It 'activates Personal before the first Editor run in a fresh Linux container' -Skip:($Os -ne 'linux') {
        $container = "unity-license-$([guid]::NewGuid().ToString('N'))"
        try {
            # Only editors are shared. Account sessions and licenses start empty.
            $runArguments = @('--env', 'UNITY_CREDENTIALS_USR', '--env', 'UNITY_CREDENTIALS_PSW',
                '--env', 'EMAIL_CREDENTIALS_USR', '--env', 'EMAIL_CREDENTIALS_PSW',
                '--mount', 'type=volume,source=unity-binaries,target=/root/Unity')
            Invoke-Docker -Context $Context -RunArguments $runArguments -Arguments @(
                'run', '--detach', '--interactive', '--init', '--no-healthcheck', '--name', $container,
                '--env', 'UNITY_CALL_TIMEOUT=900', $Image, 'cat')
            Invoke-Docker -Context $Context -Arguments @('cp', (Join-Path $PSScriptRoot 'activation.py'), "${container}:/activation.py")
            $result = Get-DockerCommandResult -Context $Context -Arguments @('exec', $container, 'python3', '-u', '/activation.py')
            $result.ExitCode | Should -Be 0 -Because ($result.Output | Out-String)
        } finally {
            Get-DockerCommandResult -Context $Context -Arguments @('rm', '--force', '--volumes', $container) | Out-Null
        }
    }
}
