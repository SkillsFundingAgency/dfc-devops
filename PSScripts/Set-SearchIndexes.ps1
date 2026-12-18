<#
.SYNOPSIS
Creates or modifies Azure Search index

.DESCRIPTION
Ensures an Azure Search index matches the supplied json document.

.PARAMETER SearchName
Azure Search name

.PARAMETER ResourceGroupName
Resource group the Azure Search belongs to

.PARAMETER IndexFilePath
Full path to the json file including file name (use either this or IndexConfigurationString)

.PARAMETER IndexConfigurationString
JSON configuration (use either this or IndexFilePath)

.EXAMPLE
Set-SearchIndexes -SearchName dfc-foo-sch -ResourceGroupName dfc-foo-rg -IndexFilePath C:\path\to\index.json

#>

param(
    [Parameter(Mandatory=$true)]
    [string] $SearchName,
    [Parameter(Mandatory=$true)]
    [string] $ResourceGroupName,
    [Parameter(Mandatory = $true, ParameterSetName = "AsString")]
    [string]$IndexConfigurationString,
    [Parameter(Mandatory = $true, ParameterSetName = "AsFilePath")]
    [string] $IndexFilePath
)

Import-Module $PSScriptRoot\..\PSModules\AzureApiFunctions

try {
    if ($PSCmdlet.ParameterSetName -eq "AsFilePath") {
        if (!(Test-Path $IndexFilePath)) {
            Write-Error "Configuration File Path can not be found"
            throw "$_"
        }
        $IndexConfiguration = Get-Content $IndexFilePath | ConvertFrom-Json
    }
    elseif ($PSCmdlet.ParameterSetName -eq "AsString") {
        $IndexConfiguration = $IndexConfigurationString | ConvertFrom-Json
    }
}
catch {
    Write-Error "Config deserialization failed, check JSON is valid"
    throw "$_"
}

$SearchParams = @{
    ResourceType      = "Microsoft.Search/searchServices"
    ResourceGroupName = $ResourceGroupName
    ResourceName      = $SearchName
    ApiVersion        = '2025-09-01'
}
$SearchResource = Get-AzResource @SearchParams

$Url = "https://$($SearchResource.name).search.windows.net/indexes"

$SearchParams = @{
    Action     = 'listAdminKeys'
    ResourceId = $SearchResource.ResourceId
    ApiVersion = '2025-05-01'
    Force      = $true
}
$SearchResourceKeys = Invoke-AzResourceAction @SearchParams

foreach ($Index in $IndexConfiguration) {
    $apiVersion = '2025-09-01'

    try {
         Write-Host "Try to get existing index $($Index.name)"
        $ExistingIndex = ApiRequest -Method GET -Url "$Url/$($Index.name)" -ApiKey $SearchResourceKeys.PrimaryKey -ApiVersion $apiVersion
    }
    catch {
        # index does not exist
        Write-Host "Creating index $($Index.name)"
        ApiRequest -Method POST -Url $Url -ApiKey $SearchResourceKeys.PrimaryKey -Body $Index -ApiVersion $apiVersion
        continue
    }

    # index exists
    Write-Verbose "Checking index $($Index.name)"
    $UpdateIndex = $false

foreach ($i in $Index.fields) {
    $ExistingField = $ExistingIndex.fields |
        Where-Object { $_.name -ceq $i.name }

    if (!$ExistingField) {
        Write-Host "Adding field $($i.name)"
        $ExistingIndex.fields += $i
        $UpdateIndex = $true
        continue
    }

    foreach ($Property in $i.PSObject.Properties) {
        $Name = $Property.Name

        $OldValue = ConvertTo-Json -InputObject $ExistingField.$Name -Depth 100 -Compress
        $NewValue = ConvertTo-Json -InputObject $Property.Value -Depth 100 -Compress

        if ($OldValue -cne $NewValue) {
            if ($Name -in @('retrievable', 'searchAnalyzer', 'synonymMaps')) {
                Write-Host "Updating $($i.name).$Name"
                $ExistingField.$Name = $Property.Value
                $UpdateIndex = $true
            }
            else {
                throw "Field $($i.name): change to $Name requires review or an index rebuild."
            }
        }
    }
}

if ($UpdateIndex) {
    Write-Host "Updating index $($Index.name)"

    $ExistingIndex.PSObject.Properties.Remove('@odata.etag')
    $ExistingIndex.PSObject.Properties.Remove('@odata.context')

    ApiRequest -Method PUT -Url "$Url/$($Index.name)" -ApiKey $SearchResourceKeys.PrimaryKey -Body $ExistingIndex -ApiVersion $apiVersion
}


}

