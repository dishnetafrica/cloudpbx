# DishNet Cloud PBX — latency test from a Windows PC at a customer site (decision D-CP12).
#   powershell -ExecutionPolicy Bypass -File tools\latency-test.ps1 [-Site "name"] [targets...]
param([string]$Site = "<site>", [int]$Count = 50, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Targets)
if (-not $Targets) {
  $Targets = @("speedtest-fra1.digitalocean.com","speedtest-lon1.digitalocean.com","speedtest-ams3.digitalocean.com","speedtest-blr1.digitalocean.com")
}
"# latency test - site: $Site - $((Get-Date).ToUniversalTime().ToString('s'))Z - $Count pings each"
"{0,-36} {1,8} {2,8} {3,8} {4,8} {5,6}" -f "target","min","avg","max","jitter","loss"
foreach ($t in $Targets) {
  $ok = @()
  for ($i = 0; $i -lt $Count; $i++) {
    try { $r = Test-Connection -ComputerName $t -Count 1 -ErrorAction Stop
          $ms = if ($r.PSObject.Properties.Name -contains 'Latency') { $r.Latency } else { $r.ResponseTime }
          $ok += [double]$ms } catch {}
  }
  if ($ok.Count -eq 0) { "{0,-36} no reply / not resolvable" -f $t; continue }
  $avg = ($ok | Measure-Object -Average).Average
  $jit = if ($ok.Count -gt 1) { (($ok[1..($ok.Count-1)] | ForEach-Object -Begin {$p=$ok[0]} -Process { [math]::Abs($_-$p); $p=$_ }) | Measure-Object -Average).Average } else { 0 }
  $loss = [math]::Round(100 * ($Count - $ok.Count) / $Count, 1)
  "{0,-36} {1,8:N1} {2,8:N1} {3,8:N1} {4,8:N1} {5,5}%" -f $t, ($ok|Measure-Object -Minimum).Minimum, $avg, ($ok|Measure-Object -Maximum).Maximum, $jit, $loss
}
""
"Guide (one-way ~ avg/2): avg < 200 ms good, 200-300 ms acceptable, > 300 ms poor for voice; jitter < 30 ms, loss < 1%."
