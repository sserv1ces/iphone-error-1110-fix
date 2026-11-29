<#
.SYNOPSIS
    Безопасный XML-патчер BuildManifest.plist для обхода ошибки iPhone 1110 / 06A6.0064 (install_splat).
.DESCRIPTION
    Изменяет MinimumSystemPartition СТРОГО внутри секции BuildIdentities, у которой одновременно:
      - Info/DeviceClass == $DeviceClass (или всех Update-секций, если DeviceClass не указан)
      - Info/RestoreBehavior == "Update"
      - Info/Variant == "Customer Upgrade Install (IPSW)"
    Секции Erase никогда не изменяются.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ManifestPath,

    [Parameter(Mandatory = $false)]
    [string]$DeviceClass = "",

    [Parameter(Mandatory = $false)]
    [int]$Delta = 0,

    [Parameter(Mandatory = $false)]
    [int]$TargetValue = 0,

    [Parameter(Mandatory = $false)]
    [string]$BackupPath = ""
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $ManifestPath)) {
    throw "Файл BuildManifest.plist не найден: $ManifestPath"
}

if ($Delta -le 0 -and $TargetValue -le 0) {
    throw "Необходимо указать либо -Delta (> 0), либо -TargetValue (> 0)."
}

# Бэкап оригинала (если ещё не создан)
if ($BackupPath -and -not (Test-Path -LiteralPath $BackupPath)) {
    Copy-Item -LiteralPath $ManifestPath -Destination $BackupPath -Force
}

function Get-PlistDictValueNode {
    param(
        [System.Xml.XmlElement]$DictNode,
        [string]$KeyName
    )
    $children = $DictNode.ChildNodes | Where-Object { $_.NodeType -eq [System.Xml.XmlNodeType]::Element }
    for ($i = 0; $i -lt $children.Count - 1; $i++) {
        if ($children[$i].Name -eq "key" -and $children[$i].InnerText -eq $KeyName) {
            return $children[$i + 1]
        }
    }
    return $null
}

# Загружаем XML с сохранением исходного форматирования Apple plist и без сетевых DTD-запросов
$settings = New-Object System.Xml.XmlReaderSettings
$settings.DtdProcessing = [System.Xml.DtdProcessing]::Ignore
$settings.XmlResolver = $null

$xml = New-Object System.Xml.XmlDocument
$xml.PreserveWhitespace = $true
$xml.XmlResolver = $null

$reader = [System.Xml.XmlReader]::Create($ManifestPath, $settings)
try {
    $xml.Load($reader)
} finally {
    $reader.Close()
}

$rootDict = $xml.SelectSingleNode("/plist/dict")
if (-not $rootDict) {
    throw "Некорректная структура BuildManifest.plist: отсутствует /plist/dict."
}

$identitiesArray = Get-PlistDictValueNode -DictNode $rootDict -KeyName "BuildIdentities"
if (-not $identitiesArray -or $identitiesArray.Name -ne "array") {
    throw "В BuildManifest.plist не найден массив BuildIdentities."
}

$results = @()
$identityDicts = $identitiesArray.ChildNodes | Where-Object { $_.NodeType -eq [System.Xml.XmlNodeType]::Element -and $_.Name -eq "dict" }

foreach ($identity in $identityDicts) {
    $infoNode = Get-PlistDictValueNode -DictNode $identity -KeyName "Info"
    if (-not $infoNode -or $infoNode.Name -ne "dict") { continue }

    $variantNode = Get-PlistDictValueNode -DictNode $infoNode -KeyName "Variant"
    $behaviorNode = Get-PlistDictValueNode -DictNode $infoNode -KeyName "RestoreBehavior"
    $classNode = Get-PlistDictValueNode -DictNode $infoNode -KeyName "DeviceClass"
    $mspNode = Get-PlistDictValueNode -DictNode $infoNode -KeyName "MinimumSystemPartition"

    if (-not $variantNode -or -not $behaviorNode -or -not $classNode -or -not $mspNode) { continue }

    $variant = $variantNode.InnerText.Trim()
    $behavior = $behaviorNode.InnerText.Trim()
    $devClass = $classNode.InnerText.Trim()

    # ЖЁСТКАЯ ЗАЩИТА: только Customer Upgrade Install (IPSW) с RestoreBehavior == Update
    if ($behavior -ne "Update") { continue }
    if ($variant -ne "Customer Upgrade Install (IPSW)") { continue }
    if ($DeviceClass -and ($devClass -ne $DeviceClass)) { continue }

    $oldVal = [int]$mspNode.InnerText.Trim()
    $newVal = if ($TargetValue -gt 0) { $TargetValue } else { $oldVal + $Delta }

    if ($newVal -le $oldVal) {
        throw "Новое значение MinimumSystemPartition ($newVal) должно быть больше исходного ($oldVal)."
    }

    $mspNode.InnerText = "$newVal"
    $results += [PSCustomObject]@{
        DeviceClass = $devClass
        Variant     = $variant
        Behavior    = $behavior
        OldValue    = $oldVal
        NewValue    = $newVal
    }
}

if ($results.Count -eq 0) {
    $msg = "Не найдена секция 'Customer Upgrade Install (IPSW)' (RestoreBehavior=Update)"
    if ($DeviceClass) {
        $msg += " для DeviceClass='$DeviceClass'. Убедись, что файл .ipsw скачан именно для твоей модели iPhone!"
    }
    throw $msg
}

# Сохраняем UTF-8 без BOM
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($ManifestPath, $false, $utf8NoBom)
try {
    $xml.Save($writer)
} finally {
    $writer.Close()
}

return $results
