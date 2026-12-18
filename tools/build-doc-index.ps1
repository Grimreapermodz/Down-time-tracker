<#
  Rebuilds the offline document library index used by the Documents tab.

  Reads every *.pdf in docs/, extracts the text page-by-page with pdftotext
  (poppler), and writes:
    docs/<slug>.json   per-document search index: { "pages": [ "page 1 text", ... ] }
    docs/docs.json     manifest the app and the service worker read to list/cache documents

  Usage (from the repo root):
    pwsh tools/build-doc-index.ps1
    pwsh tools/build-doc-index.ps1 -PdfToText "C:\path\to\pdftotext.exe"

  Needs pdftotext on PATH (or pass -PdfToText). After adding, removing or
  replacing a PDF: run this, then bump CACHE in sw.js so installed apps
  download the change. PDFs must contain real text (not scanned images) to
  be searchable.
#>
param(
  [string]$DocsDir = (Join-Path $PSScriptRoot '..\docs'),
  [string]$PdfToText = 'pdftotext'
)
$ErrorActionPreference = 'Stop'

$utf8 = New-Object System.Text.UTF8Encoding($false)   # UTF-8 without BOM
$DocsDir = (Resolve-Path $DocsDir).Path
$tmp = [System.IO.Path]::GetTempFileName()
$entries = @()

try {
  foreach ($pdf in Get-ChildItem -Path $DocsDir -Filter *.pdf | Sort-Object Name) {
    $slug = ($pdf.BaseName.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
    Write-Host "Indexing $($pdf.Name) ..."

    # -layout keeps table rows (e.g. alarm code + description) on one line.
    & $PdfToText -layout -enc UTF-8 $pdf.FullName $tmp
    if ($LASTEXITCODE -ne 0) { throw "pdftotext failed on $($pdf.Name)" }

    $raw = [System.IO.File]::ReadAllText($tmp, $utf8)
    $pages = @($raw -split "`f")
    # pdftotext ends every page (including the last) with a form feed
    if ($pages.Count -gt 1 -and $pages[-1].Trim() -eq '') { $pages = @($pages[0..($pages.Count - 2)]) }

    # collapse dot leaders (table-of-contents ".....") and whitespace to keep the index small
    $pages = @($pages | ForEach-Object { (($_ -replace '\.{4,}', ' ') -replace '\s+', ' ').Trim() })

    $indexName = "$slug.json"
    $json = ConvertTo-Json -InputObject ([ordered]@{ pages = [string[]]$pages }) -Compress -Depth 3
    [System.IO.File]::WriteAllText((Join-Path $DocsDir $indexName), $json, $utf8)

    # ?v= makes the cached URL change whenever the file does
    $v = [DateTimeOffset]::new($pdf.LastWriteTimeUtc).ToUnixTimeSeconds()
    $entries += [ordered]@{
      id    = $slug
      title = $pdf.BaseName
      pdf   = "docs/$([Uri]::EscapeDataString($pdf.Name))?v=$v"
      index = "docs/${indexName}?v=$v"
      pages = $pages.Count
      bytes = $pdf.Length
    }
    $emptyPages = @($pages | Where-Object { $_.Length -lt 20 }).Count
    Write-Host ("  {0} pages, {1:N0} chars of text, {2} page(s) with little/no text" -f $pages.Count, ($pages | Measure-Object -Property Length -Sum).Sum, $emptyPages)
  }
}
finally {
  Remove-Item $tmp -ErrorAction SilentlyContinue
}

$manifest = ConvertTo-Json -InputObject ([ordered]@{ docs = $entries }) -Depth 4
[System.IO.File]::WriteAllText((Join-Path $DocsDir 'docs.json'), $manifest, $utf8)
Write-Host "Wrote docs/docs.json with $($entries.Count) document(s)."
