# 按名字找屏幕上的一个图标，说出它的中间在哪
param([string]$Name, [string]$Class)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$A = [Windows.Automation.AutomationElement]; $from = $A::RootElement
if ($Class) { $from = $from.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition $A::ClassNameProperty, $Class)) }
foreach ($n in $Name, [IO.Path]::GetFileNameWithoutExtension($Name)) {
  $x = $from.FindFirst('Descendants', (New-Object Windows.Automation.AndCondition (New-Object Windows.Automation.PropertyCondition $A::NameProperty, $n), (New-Object Windows.Automation.PropertyCondition $A::ControlTypeProperty, ([Windows.Automation.ControlType]::ListItem))))
  if ($x) { $r = $x.Current.BoundingRectangle; "$([int]($r.X + $r.Width / 2)) $([int]($r.Y + $r.Height / 3))"; exit }
}
