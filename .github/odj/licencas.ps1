# Reune em uma pasta os textos de licenca que o pacote portatil deve levar:
# os deste diretorio, os do repositorio, os do ASIO SDK e os de cada crate
# usada na compilacao. So copia textos; nenhum codigo ou binario.
#
# LISTA.csv traz todas as crates. RESUMO.json conta as que nao trazem texto
# de licenca no proprio pacote, para conferencia manual.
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

# As mesmas crates e recursos da compilacao, sem as usadas so em testes.
$linhas = @(cargo tree --locked --target x86_64-pc-windows-msvc -e 'normal,build' --prefix none -f '{p}|{l}' -p opendj -p opendj-plugin-host -p opendj-studio --features 'opendj/pd,opendj-plugin-host/pd')
if ($LASTEXITCODE) { throw 'cargo tree falhou' }
$casa = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { "$HOME/.cargo" }
$lista = foreach ($l in @($linhas -replace ' \(\*\)$', '' | Where-Object { $_ } | Sort-Object -Unique)) {
  if ($l -notmatch '^(?<nome>\S+) v(?<versao>\S+?)(?: \(proc-macro\))?(?: \((?<origem>.+)\))?\|(?<licenca>.*)$') { throw "Linha inesperada: $l" }
  $c = [pscustomobject]@{ nome = $Matches.nome; versao = $Matches.versao; licenca = $Matches.licenca; origem = "$($Matches.origem)"; textos = 0 }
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
[ordered]@{ componentes = @($lista).Count; sem_texto = @($sem | ForEach-Object { "$($_.nome) $($_.versao) ($($_.licenca))" }) } |
  ConvertTo-Json | Set-Content "$Destino/RESUMO.json" -Encoding utf8
Write-Host "Licencas: $(@($lista).Count) componentes, $($sem.Count) sem texto no proprio pacote"
$global:LASTEXITCODE = 0
