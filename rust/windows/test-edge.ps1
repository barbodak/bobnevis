# A private temporary browser profile on a disposable GitHub runner only.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'CI only' }
$env:BOBNEVIS_TEST_EDGE = [guid]::NewGuid().ToString('N')
$folder = Join-Path $env:RUNNER_TEMP $env:BOBNEVIS_TEST_EDGE
New-Item $folder -ItemType Directory | Out-Null
$page = Join-Path $folder 'field.html'
@"
<!doctype html><meta charset="utf-8"><title>$env:BOBNEVIS_TEST_EDGE</title>
<textarea autofocus></textarea><textarea id="second"></textarea><input type="password">
<script>
document.querySelector("textarea").oninput = function () {
    if (this.value === "Bobnevis test") {
        document.getElementById("second").focus();
        document.title = "received-$env:BOBNEVIS_TEST_EDGE";
    }
};
document.getElementById("second").oninput = function () {
    if (this.value === "Bobnevis test") {
        document.querySelector("input").focus();
        document.title = "password-$env:BOBNEVIS_TEST_EDGE";
    }
};
</script>
"@ | Set-Content $page
Set-Clipboard 'Bobnevis test'
$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
$url = ([Uri]$page).AbsoluteUri
$process = Start-Process $edge -ArgumentList "--user-data-dir=`"$folder\profile`" --no-first-run --no-default-browser-check --app=$url" -PassThru
try {
    cargo test --release --locked --manifest-path desktop/Cargo.toml -- windows::browser::edge_field --ignored --exact
    if ($LASTEXITCODE) { throw 'Edge integration failed' }
} finally {
    if (!$process.HasExited) { $process.CloseMainWindow() | Out-Null }
}
