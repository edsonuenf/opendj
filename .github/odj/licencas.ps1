# Reune em uma pasta os textos de licenca que o pacote portatil deve levar:
# os deste diretorio, os do repositorio, os do ASIO SDK e os de cada crate
# usada na compilacao. So copia textos; nenhum codigo ou binario.
#
# LISTA.csv traz todas as crates e o uso de cada uma: "pacote" (entra nos
# programas) ou "compilacao" (macros e ferramentas usadas so para compilar).
# RESUMO.json traz as que nao tem texto de licenca no proprio codigo; as de
# uso "pacote" impedem a distribuicao.
#
# Uso, na raiz do codigo-fonte: licencas.ps1 -Destino PASTA
param([Parameter(Mandatory)] [string] $Destino)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$nomes = '^(licen[cs]e|copying|copyright|notice|unlicense|ofl)([-_. ].*)?$'

New-Item -ItemType Directory -Force $Destino, "$Destino/asio-sdk", "$Destino/crates" | Out-Null
Copy-Item "$PSScriptRoot/AGPL-3.0.txt", "$PSScriptRoot/AVISOS.txt" $Destino

# Os textos do repositorio, com o caminho no nome. LICENSE, NOTICE e a GPL 3
# ja vao na raiz do pacote.
$arquivos = @(git -c core.quotepath=off ls-files crates third_party)
if ($LASTEXITCODE -or -not $arquivos.Count) { throw 'git ls-files falhou' }
foreach ($a in $arquivos) {
  $folha = Split-Path $a -Leaf
  if ($folha -match $nomes -or $folha -match '-LICENSE\.md$' -or $a -ceq 'crates/engine/models/README.md') {
    $para = Join-Path "$Destino/repositorio" $a
    New-Item -ItemType Directory -Force (Split-Path $para) | Out-Null
    Copy-Item -LiteralPath $a -Destination $para
  }
}

# ASIO SDK: a licenca e o aviso que os arquivos de host\ exigem nos binarios.
$sdk = $env:CPAL_ASIO_DIR
if (-not $sdk) { throw 'CPAL_ASIO_DIR ausente' }
Copy-Item "$sdk/LICENSE.txt" "$Destino/asio-sdk/LICENSE.txt"
$aviso = foreach ($l in Get-Content "$sdk/host/asiodrivers.cpp") { if ($l -notlike '//*') { break }; $l }
if (($aviso -join ' ') -notmatch 'Redistributions in binary form') { throw 'Aviso dos arquivos host do ASIO SDK nao encontrado' }
$aviso | Set-Content "$Destino/asio-sdk/HOST-NOTICE.txt" -Encoding utf8

# Sem cache o codigo das crates ainda nao esta no runner.
cargo fetch --locked --target x86_64-pc-windows-msvc
if ($LASTEXITCODE) { throw 'cargo fetch falhou' }

# As mesmas crates e recursos da compilacao, sem as usadas so em testes.
function Get-Crates($tipos) {
  $linhas = @(cargo tree --locked --target x86_64-pc-windows-msvc -e $tipos --prefix none -f '{p}|{l}' -p opendj -p opendj-plugin-host -p opendj-studio --features 'opendj/pd,opendj-plugin-host/pd')
  if ($LASTEXITCODE) { throw 'cargo tree falhou' }
  $linhas -replace ' \(\*\)$', '' | Where-Object { $_ } | Sort-Object -Unique
}
$linhas = @(Get-Crates 'normal,build')
$noPacote = @(Get-Crates 'normal,no-proc-macro')
foreach ($p in 'opendj', 'opendj-plugin-host', 'opendj-studio') {
  if (-not @($noPacote -like "$p v*").Count) { throw "Inventario incompleto: falta $p" }
}
$casa = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { "$HOME/.cargo" }
$lista = foreach ($l in $linhas) {
  if ($l -notmatch '^(?<nome>\S+) v(?<versao>\S+?)(?: \(proc-macro\))?(?: \((?<origem>.+)\))?\|(?<licenca>.*)$') { throw "Linha inesperada: $l" }
  $c = [pscustomobject]@{ nome = $Matches.nome; versao = $Matches.versao; licenca = $Matches.licenca; origem = "$($Matches.origem)"; uso = $(if ($noPacote -ccontains $l) { 'pacote' } else { 'compilacao' }); textos = 0 }
  # As crates locais ja foram cobertas pelos textos do repositorio.
  if ($c.origem -and $c.origem -notlike 'http*') { $c.origem = 'repositorio'; $c; continue }
  $busca = if ($c.origem) { "$casa/git/checkouts/*/$(($c.origem -split '#')[-1].Substring(0, 7))*" }
    else { "$casa/registry/src/*/$($c.nome)-$($c.versao)" }
  if (-not $c.origem) { $c.origem = 'crates.io' }
  $pasta = @(Get-Item $busca)
  if ($pasta.Count -ne 1) { throw "Codigo da crate nao encontrado: $($c.nome) $($c.versao)" }
  $raiz = $pasta[0].FullName
  $textos = @(Get-ChildItem -LiteralPath $raiz -Recurse -File -Force |
    Where-Object { $_.Name -match $nomes -and $_.Extension -notin '.rs', '.c', '.h', '.py', '.js' })
  foreach ($t in $textos) {
    $para = "$Destino/crates/$($c.nome)-$($c.versao)/$($t.FullName.Substring($raiz.Length + 1))"
    New-Item -ItemType Directory -Force (Split-Path $para) | Out-Null
    Copy-Item -LiteralPath $t.FullName -Destination $para
  }
  $c.textos = $textos.Count
  $c
}
$lista | Export-Csv "$Destino/LISTA.csv" -NoTypeInformation -Encoding utf8
$sem = @($lista | Where-Object { $_.origem -ne 'repositorio' -and $_.textos -eq 0 })

@(
  'Source of this package'
  '======================'
  ''
  "Source:       $env:GITHUB_SERVER_URL/$env:GITHUB_REPOSITORY/tree/$env:COMMIT_OBTIDO"
  "Build steps:  $env:GITHUB_SERVER_URL/$env:GITHUB_REPOSITORY/blob/$env:GITHUB_WORKFLOW_SHA/.github/workflows/odj-windows-manual.yml"
  "ASIO SDK:     $env:ASIO_URL"
  "              SHA-256 $env:ASIO_OBTIDO"
  'Dependencies: the versions and checksums in Cargo.lock; LISTA.csv lists them.'
) | Set-Content "$Destino/FONTE.txt" -Encoding utf8
$sem = @($sem | ForEach-Object { [pscustomobject]@{ uso = $_.uso; crate = "$($_.nome) $($_.versao) ($($_.licenca))" } })
[ordered]@{
  componentes             = @($lista).Count
  no_pacote               = @($lista | Where-Object { $_.uso -eq 'pacote' }).Count
  sem_texto_no_pacote     = @($sem | Where-Object { $_.uso -eq 'pacote' } | ForEach-Object { $_.crate })
  sem_texto_na_compilacao = @($sem | Where-Object { $_.uso -ne 'pacote' } | ForEach-Object { $_.crate })
} | ConvertTo-Json | Set-Content "$Destino/RESUMO.json" -Encoding utf8

# A pasta e publicada: nada alem de texto (UTF-16 tem bytes nulos, mas avisa).
foreach ($a in Get-ChildItem $Destino -Recurse -File -Force) {
  $b = [IO.File]::ReadAllBytes($a.FullName)
  $utf16 = $b.Length -ge 2 -and (($b[0] -eq 0xFF -and $b[1] -eq 0xFE) -or ($b[0] -eq 0xFE -and $b[1] -eq 0xFF))
  if (-not $utf16 -and [Array]::IndexOf($b, [byte]0) -ge 0) { throw "Arquivo binario entre as licencas: $($a.Name)" }
}
Write-Host "Licencas: $(@($lista).Count) componentes, $($sem.Count) sem texto no proprio pacote"
$global:LASTEXITCODE = 0
