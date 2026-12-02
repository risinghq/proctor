function Get-RoomPublication {
    param([string]$SharePath, [string[]]$Devices)

    if (-not (Test-Path -LiteralPath $SharePath -PathType Container -ErrorAction Stop)) {
        throw 'The exam share is not reachable.'
    }
    $versions = @{}
    foreach ($device in $Devices) {
        $pointers = @(@('Device', 'Dispositivo') | ForEach-Object {
            Join-Path (Join-Path $SharePath "$_ $device") 'publication.txt'
        } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf -ErrorAction Stop })
        if ($pointers.Count -gt 1) { throw "Multiple publication folders exist for device $device." }
        if ($pointers.Count -eq 1) {
            $id = (Get-Content -LiteralPath $pointers[0] -Raw -ErrorAction Stop).Trim()
            if ($id -notmatch '^[0-9a-f]{32}$') { throw "Invalid publication pointer for device $device." }
            $versions[$device] = $id
        }
    }
    return $versions
}
