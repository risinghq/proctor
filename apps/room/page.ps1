function Get-ConsolePage {
    # The room page, keyed by request path. The session key goes into the HTML
    # only: a page from another origin cannot read it, so it cannot publish.
    param(
        [Parameter(Mandatory)][ValidateSet('es', 'en')][string]$Language,
        [Parameter(Mandatory)][string]$SessionKey
    )
    $web = Join-Path $PSScriptRoot 'web'
    $html = [IO.File]::ReadAllText((Join-Path $web 'index.html')).Replace('{{Language}}', $Language).Replace('{{Session}}', $SessionKey)
    $index = @{ Bytes = [Text.Encoding]::UTF8.GetBytes($html); ContentType = 'text/html; charset=utf-8' }
    @{
        '/'            = $index
        '/index.html'  = $index
        '/console.css' = @{ Bytes = [IO.File]::ReadAllBytes((Join-Path $web 'console.css')); ContentType = 'text/css; charset=utf-8' }
        '/console.js'  = @{ Bytes = [IO.File]::ReadAllBytes((Join-Path $web 'console.js')); ContentType = 'text/javascript; charset=utf-8' }
    }
}
