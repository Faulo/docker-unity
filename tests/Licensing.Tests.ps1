param(
    [string] $Namespace, [string] $Name, [string] $Variant,
    [string] $Context, [string] $Image, [string] $Os,
    [AllowEmptyCollection()] [string[]] $DockerRunArguments
)

. (Join-Path $PSScriptRoot 'licensing/License.Tests.ps1') @PSBoundParameters
