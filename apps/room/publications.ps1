function Get-RoomFolder {
    # The share folders of the registered devices, as @{device = folder name}.
    # Marker narrows the answer to folders that already hold that file.
    param([string]$SharePath, [string[]]$Devices, [string]$Marker)

    if (-not (Test-Path -LiteralPath $SharePath -PathType Container -ErrorAction Stop)) {
        throw 'The exam share is not reachable.'
    }
    $folders = @{}
    foreach ($device in $Devices) {
        $found = @(@('Device', 'Dispositivo') | ForEach-Object { "$_ $device" } | Where-Object {
            $path = Join-Path $SharePath $_
            if ($Marker) { Test-Path -LiteralPath (Join-Path $path $Marker) -PathType Leaf -ErrorAction Stop }
            else { Test-Path -LiteralPath $path -PathType Container -ErrorAction Stop }
        })
        if ($found.Count -gt 1) { throw "Multiple publication folders exist for device $device." }
        if ($found.Count -eq 1) { $folders[$device] = $found[0] }
    }
    return $folders
}

function Get-RoomPublication {
    param([string]$SharePath, [string[]]$Devices)

    $folders = Get-RoomFolder -SharePath $SharePath -Devices $Devices -Marker 'publication.txt'
    $versions = @{}
    foreach ($device in $folders.Keys) {
        $pointer = Join-Path (Join-Path $SharePath $folders[$device]) 'publication.txt'
        $id = (Get-Content -LiteralPath $pointer -Raw -ErrorAction Stop).Trim()
        if ($id -notmatch '^[0-9a-f]{32}$') { throw "Invalid publication pointer for device $device." }
        $versions[$device] = $id
    }
    return $versions
}

function Get-RoomExam {
    # One entry per publication that any device currently points at. An entry
    # whose schedule cannot be read keeps its folders and has no title or times,
    # so one damaged folder does not hide the other exams.
    param([string]$SharePath, [hashtable]$Publications)

    $folders = Get-RoomFolder -SharePath $SharePath -Devices @($Publications.Keys) -Marker 'publication.txt'
    foreach ($group in ($Publications.GetEnumerator() | Group-Object -Property Value)) {
        $names = @($group.Group | ForEach-Object { $folders[$_.Key] } | Sort-Object)
        $exam = [pscustomobject]@{ id = $group.Name; title = $null; opensAt = $null; closesAt = $null; folders = $names }
        try {
            $path = Join-Path $SharePath (Join-Path $names[0] "publications\$($group.Name)\exam.json")
            $schedule = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            $opensAt = ([datetimeoffset]$schedule.opensAt).ToString('o')
            $closesAt = ([datetimeoffset]$schedule.closesAt).ToString('o')
            $exam.title = [string]$schedule.title
            $exam.opensAt = $opensAt
            $exam.closesAt = $closesAt
        }
        catch {
            Write-Warning "Cannot read the schedule of publication $($group.Name): $($_.Exception.Message)"
        }
        $exam
    }
}

function Get-RoomSchedule {
    # The opening and closing times that start or close a published exam at Now.
    param(
        [ValidateSet('start', 'close')][string]$Action,
        [datetimeoffset]$OpensAt,
        [datetimeoffset]$ClosesAt,
        [datetimeoffset]$Now
    )

    if ($ClosesAt -le $Now) { throw 'The exam is already closed. Publish it again with new times.' }
    if ($Action -eq 'start') { return @{ OpensAt = $Now; ClosesAt = $ClosesAt } }
    # An exam closed before it opened still needs an opening before the closing.
    if ($OpensAt -ge $Now) { $OpensAt = $Now.AddMinutes(-1) }
    return @{ OpensAt = $OpensAt; ClosesAt = $Now }
}

function Publish-RoomSchedule {
    # Publishes the PDF already on the share again with the times Action gives.
    param(
        [string]$SharePath,
        [string[]]$Devices,
        [string]$Id,
        [string]$Action,
        [datetimeoffset]$Now
    )

    $publications = Get-RoomPublication -SharePath $SharePath -Devices $Devices
    $exam = @(Get-RoomExam -SharePath $SharePath -Publications $publications | Where-Object { $_.id -ceq $Id })
    if ($exam.Count -ne 1) { throw 'That publication is no longer current. Check the list and try again.' }
    if (-not $exam[0].opensAt) { throw 'The schedule of that publication cannot be read. Publish it again.' }
    $schedule = Get-RoomSchedule -Action $Action -OpensAt $exam[0].opensAt -ClosesAt $exam[0].closesAt -Now $Now
    $pdf = Join-Path $SharePath (Join-Path $exam[0].folders[0] "publications\$Id\Exam.pdf")
    & (Join-Path $PSScriptRoot 'publish.ps1') -Pdf $pdf -SharePath $SharePath -DeviceFolder $exam[0].folders `
        -Title $exam[0].title -OpensAt $schedule.OpensAt -ClosesAt $schedule.ClosesAt
}
