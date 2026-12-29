# 借来的电脑上当「别的程序」用：能打字、能接文件；-Full 就占满整个屏幕，像游戏那样
param([string]$Log, [switch]$Full)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$f = New-Object Windows.Forms.Form; $f.Text = 'Taker'; $f.StartPosition = 'Manual'
if ($Full) { $f.FormBorderStyle = 'None'; $f.BackColor = 'DarkGreen'; $f.Bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds }
else { $f.Bounds = New-Object Drawing.Rectangle 20, 440, 420, 260 }
$t = New-Object Windows.Forms.TextBox; $t.Multiline = $true; $t.Dock = 'Top'; $t.Height = 90; $t.AllowDrop = $false
$t.add_TextChanged({ [IO.File]::WriteAllText("$Log.text", $t.Text) }); if (-not $Full) { $f.Controls.Add($t) }
$f.AllowDrop = $true
$f.add_DragEnter({ if ($_.Data.GetDataPresent('FileDrop')) { $_.Effect = 'Copy' } })
$f.add_DragDrop({ [IO.File]::AppendAllLines("$Log.drop", [string[]]$_.Data.GetData('FileDrop')) })
$f.add_Shown({ $f.Activate() })
[Windows.Forms.Application]::Run($f)
