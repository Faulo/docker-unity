ARG OS_BASE=ltsc2019
FROM mcr.microsoft.com/dotnet/sdk:9.0-nanoserver-1809 AS build

WORKDIR C:/solution

ENV NUGET_PACKAGES=C:/nuget/packages

COPY . .

# Nano Server uses cmd; exclude temporary restore caches from the compiler layer.
RUN ["cmd.exe", "/D", "/S", "/C", "dotnet publish --runtime win-x64 --disable-build-servers && dotnet nuget locals all --clear"]

FROM faulo/choco:windows-${OS_BASE}

ARG OS_BASE

SHELL ["C:/Windows/System32/WindowsPowerShell/v1.0/powershell", "-ExecutionPolicy", "Bypass", "-NonInteractive", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

WORKDIR C:/unity

# Unity requires the full Windows API surface supplied by this image family.
ENV COMPLUS_RUNNING_IN_CONTAINER=1
ENV COMPLUS_NGenProtectedProcess_FeatureEnabled=0
# hadolint shell=powershell
RUN $policyKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; \
    Set-ItemProperty -LiteralPath $policyKey -Name ConsentPromptBehaviorAdmin -Value 0; \
    Set-ItemProperty -LiteralPath $policyKey -Name PromptOnSecureDesktop -Value 0

# Keep the full desktop API surface visible as an explicit image invariant.
# hadolint shell=powershell
RUN foreach ($dll in 'ddraw.dll', 'dsound.dll', 'glu32.dll', 'opengl32.dll', 'avicap32.dll', 'msvfw32.dll') { \
        $path = Join-Path $env:WINDIR ('System32\' + $dll); \
        if (-not (Test-Path -LiteralPath $path)) { throw ('Desktop runtime DLL not found: ' + $path) } \
    }; \
    foreach ($typeName in 'Windows.UI.ViewManagement.UISettings', 'Windows.UI.ViewManagement.AccessibilitySettings') { \
        $type = [Type]::GetType(($typeName + ', Windows, ContentType=WindowsRuntime'), $true); \
        $instance = [Activator]::CreateInstance($type); \
        if ($null -eq $instance) { throw ('Failed to activate WinRT type: ' + $typeName) } \
    }

# Tools
ARG DOTNET_VERSION=9.0
ENV DOTNET_VERSION="${DOTNET_VERSION}"
ENV DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=0
ENV DOTNET_CLI_UI_LANGUAGE=en
ARG BLENDER_SERIES=4.5
COPY windows/unity.nuspec unity.nuspec
COPY windows/unity-build.nuspec unity-build.nuspec
# hadolint shell=powershell
RUN if ($env:DOTNET_VERSION -notmatch '^\d+\.\d+$') { throw "Invalid .NET SDK feature version: $env:DOTNET_VERSION" }; \
    $seriesMatch = [regex]::Match($env:BLENDER_SERIES, '^(?<major>\d+)\.(?<minor>\d+)$'); \
    if (-not $seriesMatch.Success) { throw "Invalid Blender series: $env:BLENDER_SERIES" }; \
    $nextSeries = '{0}.{1}' -f $seriesMatch.Groups['major'].Value, ([int]$seriesMatch.Groups['minor'].Value + 1); \
    [xml]$packageSpec = Get-Content -LiteralPath unity.nuspec; \
    $dotnetDependencies = @($packageSpec.package.metadata.dependencies.dependency | Where-Object id -like 'dotnet-*-sdk'); \
    if ($dotnetDependencies.Count -ne 1) { throw "Expected one .NET SDK dependency, found $($dotnetDependencies.Count)" }; \
    $dotnetDependencies[0].SetAttribute('id', 'dotnet-' + $env:DOTNET_VERSION + '-sdk'); \
    $blenderDependencies = @($packageSpec.package.metadata.dependencies.dependency | Where-Object id -eq 'blender'); \
    if ($blenderDependencies.Count -ne 1) { throw "Expected one Blender dependency, found $($blenderDependencies.Count)" }; \
    $blenderDependencies[0].SetAttribute('version', '[' + $env:BLENDER_SERIES + ',' + $nextSeries + ')'); \
    $packageSpec.Save((Resolve-Path -LiteralPath unity.nuspec)); \
    choco-install C:\unity\unity.nuspec C:\unity\unity-build.nuspec; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to install unity dependencies' }; \
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine'); \
    $env:PATH = $machinePath + ';' + $env:PATH; \
    $installedSdkVersion = dotnet --version; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to query the installed .NET SDK' }; \
    if ($installedSdkVersion -notmatch ('^' + [regex]::Escape($env:DOTNET_VERSION) + '\.')) { throw "Unexpected .NET SDK version: $installedSdkVersion" }; \
    $dotnetToolsDirectory = Join-Path $env:USERPROFILE '.dotnet\tools'; \
    [Environment]::SetEnvironmentVariable('Path', $dotnetToolsDirectory + ';' + $machinePath, 'Machine'); \
    Remove-Item -LiteralPath C:\unity\unity.nuspec, C:\unity\unity-build.nuspec -Force

# A real compilation and execution verifies the SDK beyond package records.
# hadolint shell=powershell
RUN dotnet new console --output C:\unity\sdk-smoke --framework ('net' + $env:DOTNET_VERSION); \
    if ($LASTEXITCODE -ne 0) { throw '.NET SDK project creation failed' }; \
    dotnet build C:\unity\sdk-smoke --configuration Release; \
    if ($LASTEXITCODE -ne 0) { throw '.NET SDK compilation failed' }; \
    dotnet run --project C:\unity\sdk-smoke --configuration Release --no-build; \
    if ($LASTEXITCODE -ne 0) { throw '.NET SDK execution failed' }; \
    Remove-Item -LiteralPath C:\unity\sdk-smoke -Recurse -Force

# DocFX
# hadolint shell=powershell
RUN dotnet tool update --global docfx; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to install DocFX' }; \
    docfx --version; \
    if ($LASTEXITCODE -ne 0) { throw 'DocFX smoke check failed' }

# Unity-generated projects can target .NET Framework 4.7.1. Its Developer Pack
# is a normal Chocolatey dependency rather than copied reference assemblies.
# hadolint shell=powershell
RUN $referenceAssembly = 'C:\Program Files (x86)\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.7.1\mscorlib.dll'; \
    if (-not (Test-Path -LiteralPath $referenceAssembly)) { throw '.NET Framework 4.7.1 Developer Pack is unavailable' }

# Use the supported Visual Studio 2019 servicing baseline because Visual Studio
# 2022 MSBuild is incompatible with the .NET Framework build host used here.
COPY windows/WindowsBase C:/unity/WindowsBase
# hadolint shell=powershell
RUN & 'C:\unity\WindowsBase\install.ps1'; \
    Remove-Item -LiteralPath C:\unity\WindowsBase -Recurse -Force

# The NSIS process can hang in a container; retain the verified archive fallback.
ENV UNITY_HUB_VERSION=3.22.6
# hadolint shell=powershell
RUN $installer = 'C:\UnityHubSetup.exe'; \
    $hubDirectory = 'C:\Program Files\Unity Hub'; \
    $hubExecutable = Join-Path $hubDirectory 'Unity Hub.exe'; \
    Invoke-WebRequest -Uri 'https://public-cdn.cloud.unity3d.com/hub/prod/3.22.6/UnityHubSetup-3.22.6-x64.exe' -OutFile $installer; \
    $actualHash = (Get-FileHash -Algorithm SHA256 $installer).Hash; \
    if ($actualHash -ne '2BD8B7086C0BC986F033A31B55BC5D1F5452D10CAB66B5F41C98AB5D84CABFA2') { \
        throw "Unity Hub installer checksum mismatch: $actualHash" \
    }; \
    $extractRoot = 'C:\UnityHubSetup'; \
    $sevenZip = 'C:\ProgramData\chocolatey\lib\7zip.portable\tools\7z.exe'; \
    Remove-Item -LiteralPath $extractRoot -Recurse -Force -ErrorAction SilentlyContinue; \
    $extractArgument = '-o' + $extractRoot; \
    & $sevenZip x $installer $extractArgument -y | Out-Null; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to extract the Unity Hub installer' }; \
    $appArchives = @(Get-ChildItem -LiteralPath $extractRoot -Filter 'app-64.7z' -Recurse); \
    if ($appArchives.Count -ne 1) { throw "Expected one Unity Hub app archive, found $($appArchives.Count)" }; \
    $appArchive = $appArchives[0].FullName; \
    $uninstaller = (Get-ChildItem -LiteralPath $extractRoot -Filter 'Uninstall Unity Hub.exe' -Recurse | Select-Object -First 1).FullName; \
    $process = Start-Process -FilePath $installer -ArgumentList '/S' -WindowStyle Hidden -PassThru; \
    $installerExited = $process.WaitForExit(30000); \
    $needsExtraction = -not $installerExited; \
    if ($installerExited -and $process.ExitCode -ne 0) { $needsExtraction = $true }; \
    if (-not (Test-Path -LiteralPath $hubExecutable)) { $needsExtraction = $true }; \
    if ($needsExtraction) { \
        if (-not $process.HasExited) { \
            taskkill.exe /PID $process.Id /T /F | Out-Null; \
            if (-not $process.HasExited) { $process.Kill() }; \
            $process.WaitForExit() \
        }; \
        Remove-Item -LiteralPath $hubDirectory -Recurse -Force -ErrorAction SilentlyContinue; \
        $hubExtractArgument = '-o' + $hubDirectory; \
        & $sevenZip x $appArchive $hubExtractArgument -y | Out-Null; \
        if ($LASTEXITCODE -ne 0) { throw 'Failed to extract the Unity Hub application' }; \
        Copy-Item -LiteralPath $uninstaller -Destination $hubDirectory \
    }; \
    $installedVersion = (Get-Item $hubExecutable).VersionInfo.FileVersion; \
    if ($installedVersion -ne $env:UNITY_HUB_VERSION) { throw "Unexpected Unity Hub version: $installedVersion" }; \
    $hubRegistryKey = 'HKLM:\SOFTWARE\Unity Technologies\Hub'; \
    New-Item -Path $hubRegistryKey -Force | Out-Null; \
    New-ItemProperty -Path $hubRegistryKey -Name 'InstallLocation' -Value $hubDirectory -PropertyType String -Force | Out-Null; \
    Remove-Item -LiteralPath $extractRoot -Recurse -Force; \
    Remove-Item -Force $installer

# Resume large Editor downloads after temporary CDN stalls and launch the
# installer helper directly because Windows containers cannot display UAC.
COPY windows/patch-unity-hub.ps1 C:/unity/patch-unity-hub.ps1
# hadolint shell=powershell
RUN & C:\unity\patch-unity-hub.ps1; \
    Remove-Item -Force C:\unity\patch-unity-hub.ps1; \
    choco uninstall faulo-unity-build --no-progress --yes; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to remove the temporary build-tool package' }; \
    choco uninstall 7zip.portable --no-progress --yes; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to remove the temporary archive tool' }

COPY windows/php-extensions.ini C:/tools/php84/unity-extensions.ini
# hadolint shell=powershell
RUN $imapVersion = (Invoke-WebRequest -UseBasicParsing 'https://pecl.php.net/rest/r/imap/latest.txt').Content.Trim(); \
    $imapArchive = 'C:\php-imap.zip'; \
    $imapRoot = 'C:\php-imap'; \
    $imapUri = 'https://windows.php.net/downloads/pecl/releases/imap/' + $imapVersion + '/php_imap-' + $imapVersion + '-8.4-nts-vs17-x64.zip'; \
    Invoke-WebRequest -Uri $imapUri -OutFile $imapArchive; \
    Expand-Archive -LiteralPath $imapArchive -DestinationPath $imapRoot; \
    Move-Item -LiteralPath (Join-Path $imapRoot 'php_imap.dll') -Destination C:\tools\php84\ext\php_imap.dll; \
    Remove-Item -LiteralPath $imapArchive, $imapRoot -Recurse -Force; \
    Get-Content C:/tools/php84/unity-extensions.ini | Add-Content -Path C:/tools/php84/php.ini; \
    $modules = @(php -m); \
    if ($modules -notcontains 'imap') { throw 'PHP IMAP extension is unavailable' }; \
    if ($modules -notcontains 'xsl') { throw 'PHP XSL extension is unavailable' }

# hadolint shell=powershell
RUN $blenderDirectory = 'C:\Program Files\Blender Foundation\Blender ' + $env:BLENDER_SERIES; \
    $blenderExecutable = Join-Path $blenderDirectory 'blender.exe'; \
    if (-not (Test-Path -LiteralPath $blenderExecutable)) { throw "Blender executable not found: $blenderExecutable" }; \
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine'); \
    [Environment]::SetEnvironmentVariable('Path', $blenderDirectory + ';' + $machinePath, 'Machine'); \
    $blenderFileClass = 'blender.' + $env:BLENDER_SERIES; \
    $classesRoot = 'HKLM:\SOFTWARE\Classes'; \
    foreach ($extension in '.blend', '.fbx') { \
        $extensionKey = Join-Path $classesRoot $extension; \
        New-Item -Path $extensionKey -Force | Out-Null; \
        Set-Item -Path $extensionKey -Value $blenderFileClass \
    }; \
    $openCommandKey = Join-Path $classesRoot "$blenderFileClass\shell\open\command"; \
    New-Item -Path $openCommandKey -Force | Out-Null; \
    $quote = [char]34; \
    $openCommand = $quote + $blenderExecutable + $quote + ' ' + $quote + '%1' + $quote; \
    Set-Item -Path $openCommandKey -Value $openCommand; \
    foreach ($extension in '.blend', '.fbx') { \
        $registeredClass = (Get-Item (Join-Path $classesRoot $extension)).GetValue(''); \
        if ($registeredClass -ne $blenderFileClass) { throw "Unexpected $extension file association: $registeredClass" } \
    }; \
    $registeredCommand = (Get-Item $openCommandKey).GetValue(''); \
    if ($registeredCommand -ne $openCommand) { throw "Unexpected Blender open command: $registeredCommand" }

# Test
# hadolint shell=powershell
RUN git config --global --add safe.directory *; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to configure Git safe directories' }; \
    curl.exe --version; \
    if ($LASTEXITCODE -ne 0) { throw 'curl smoke check failed' }; \
    git --version; \
    if ($LASTEXITCODE -ne 0) { throw 'Git smoke check failed' }; \
    php --version; \
    if ($LASTEXITCODE -ne 0) { throw 'PHP smoke check failed' }; \
    composer --version; \
    if ($LASTEXITCODE -ne 0) { throw 'Composer smoke check failed' }; \
    blender --version; \
    if ($LASTEXITCODE -ne 0) { throw 'Blender smoke check failed' }; \
    git lfs version; \
    if ($LASTEXITCODE -ne 0) { throw 'Git LFS smoke check failed' }; \
    python --version; \
    if ($LASTEXITCODE -ne 0) { throw 'Python smoke check failed' }; \
    ffmpeg -version; \
    if ($LASTEXITCODE -ne 0) { throw 'FFmpeg smoke check failed' }; \
    dotnet --version; \
    if ($LASTEXITCODE -ne 0) { throw '.NET smoke check failed' }

ENV UNITY="unity"
ENV COMPOSER_ALLOW_SUPERUSER="1"
ENV COMPOSER="C:/unity/composer.json"
ENV COMPOSER_VENDOR_DIR="C:/unity/vendor"

ENV UNITY_LOGGING="stdin stdout stderr"
ENV UNITY_ACCELERATOR_ENDPOINT=""
ENV UNITY_NO_GRAPHICS="1"

# Windows containers cannot start Electron's sandboxed GPU process. Keep Unity's
# documented CLI syntax externally and translate it before launching Hub.
COPY --from=build C:/solution/windows/UnityHub/bin/Release/net9.0/win-x64/publish/unity-hub-launcher.exe C:/unity/publish/unity-hub-launcher.exe
COPY --from=build C:/solution/common/Unity/bin/Release/net9.0/win-x64/publish/unity.exe C:/unity/publish/unity.exe
# hadolint shell=powershell
# hadolint ignore=DL4006
RUN $hubArtifact = 'C:\unity\publish\unity-hub-launcher.exe'; \
    $unityArtifact = 'C:\unity\publish\unity.exe'; \
    $hub = 'C:\Program Files\Unity Hub\Unity Hub.exe'; \
    Move-Item -LiteralPath $hub -Destination 'C:\Program Files\Unity Hub\Unity Hub.real.exe'; \
    Move-Item -LiteralPath $hubArtifact -Destination $hub; \
    Copy-Item -LiteralPath $unityArtifact -Destination C:\Windows\unity.exe; \
    New-Item -ItemType HardLink -Path C:\Windows\unity-sidecar.exe -Target C:\Windows\unity.exe | Out-Null; \
    Remove-Item -LiteralPath C:\unity\publish -Recurse -Force

ENV UNITY_CALL_TIMEOUT=86400
ENV UNITY_MCP=0

ARG UNITY_TIMEOUT="14400"
ARG SLOTHSOFT_UNITY_VERSION="^3.0.0"
# Invoke PHP directly so the batch shim cannot consume the caret constraint.
# hadolint shell=powershell
RUN php (Join-Path $env:ProgramData 'ComposerSetup/bin/composer.phar') require ('slothsoft/unity:' + $env:SLOTHSOFT_UNITY_VERSION); \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to require slothsoft/unity' }; \
    composer config process-timeout $env:UNITY_TIMEOUT; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to configure the Composer process timeout' }; \
    composer update --no-interaction --no-dev --optimize-autoloader --classmap-authoritative; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to update Unity dependencies' }

# Refresh the install layer when NuGet publishes an analyzer release.
ADD https://api.nuget.org/v3-flatcontainer/microsoft.unity.analyzers/index.json C:/unity/analyzers-setup/versions.json
COPY common/Unity.Analyzers C:/unity/analyzers-setup
# hadolint shell=powershell
RUN dotnet restore C:/unity/analyzers-setup/Install.csproj --packages C:/unity/analyzer-packages; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to restore Unity analyzers' }; \
    dotnet msbuild C:/unity/analyzers-setup/Install.csproj -target:InstallUnityAnalyzers; \
    if ($LASTEXITCODE -ne 0) { throw 'Failed to install Unity analyzers' }; \
    Remove-Item -LiteralPath C:/unity/analyzers-setup, C:/unity/analyzer-packages -Recurse -Force

# Test
# hadolint shell=powershell
RUN unity --help; \
    if ($LASTEXITCODE -ne 0) { throw 'Unity command smoke check failed' }; \
    pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion'; \
    if ($LASTEXITCODE -ne 0) { throw 'PowerShell smoke check failed' }; \
    Remove-Item -LiteralPath C:\ProgramData\unity-runtime -Recurse -Force -ErrorAction SilentlyContinue

VOLUME ["C:/Program Files/Unity/Hub/Editor", "C:/Users/ContainerAdministrator/AppData/Roaming/Unity", "C:/Users/ContainerAdministrator/AppData/Roaming/UnityHub", "C:/Users/ContainerAdministrator/AppData/Local/Unity", "C:/ProgramData/Unity"]

EXPOSE 8080

HEALTHCHECK --interval=60s --timeout=10s --start-period=30s --retries=3 \
    CMD ["unity-sidecar", "health"]

CMD ["unity-sidecar"]
