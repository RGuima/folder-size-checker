Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---------- helpers ----------

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return "{0:N2} GB" -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    return "$Bytes B"
}

# Script text executed inside a background runspace to compute a folder's
# total size (recursively) without freezing the UI thread.
$sizeCalcScript = {
    param([string]$Path)

    $total = [long]0
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Path)

    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        $entries = $null
        try {
            $entries = [System.IO.Directory]::EnumerateFileSystemEntries($current)
        } catch {
            continue
        }
        foreach ($entry in $entries) {
            try {
                $attr = [System.IO.File]::GetAttributes($entry)
                if ($attr -band [System.IO.FileAttributes]::ReparsePoint) {
                    continue
                }
                if ($attr -band [System.IO.FileAttributes]::Directory) {
                    $stack.Push($entry)
                } else {
                    $total += (New-Object System.IO.FileInfo($entry)).Length
                }
            } catch {
                continue
            }
        }
    }
    return $total
}

# ---------- state ----------

$script:pending = New-Object 'System.Collections.Generic.List[object]'

function Start-SizeCalc {
    param($Node, [string]$Path)

    $Node.Text = "$($Node.Tag.Name)  (calculating...)"

    $ps = [powershell]::Create()
    [void]$ps.AddScript($sizeCalcScript).AddArgument($Path)
    $async = $ps.BeginInvoke()

    $entry = [pscustomobject]@{
        Node  = $Node
        PS    = $ps
        Async = $async
    }
    $script:pending.Add($entry)
}

# ---------- UI ----------

$form = New-Object System.Windows.Forms.Form
$form.Text = "Folder Size Checker"
$form.Width = 760
$form.Height = 600
$form.StartPosition = "CenterScreen"

$pathBox = New-Object System.Windows.Forms.TextBox
$pathBox.Location = New-Object System.Drawing.Point(10, 12)
$pathBox.Width = 560
$pathBox.Text = "C:\"

$browseBtn = New-Object System.Windows.Forms.Button
$browseBtn.Text = "Browse..."
$browseBtn.Location = New-Object System.Drawing.Point(580, 10)
$browseBtn.Width = 80

$goBtn = New-Object System.Windows.Forms.Button
$goBtn.Text = "Go"
$goBtn.Location = New-Object System.Drawing.Point(665, 10)
$goBtn.Width = 70

$thresholdLabel = New-Object System.Windows.Forms.Label
$thresholdLabel.Text = "Ignore folders smaller than:"
$thresholdLabel.Location = New-Object System.Drawing.Point(10, 46)
$thresholdLabel.Width = 165
$thresholdLabel.TextAlign = "MiddleLeft"

$thresholdInput = New-Object System.Windows.Forms.NumericUpDown
$thresholdInput.Location = New-Object System.Drawing.Point(178, 43)
$thresholdInput.Width = 80
$thresholdInput.Minimum = 0
$thresholdInput.Maximum = 1000000
$thresholdInput.Value = 400
$thresholdInput.ThousandsSeparator = $true

$thresholdUnitLabel = New-Object System.Windows.Forms.Label
$thresholdUnitLabel.Text = "MB  (applies to folders you expand from now on)"
$thresholdUnitLabel.Location = New-Object System.Drawing.Point(262, 46)
$thresholdUnitLabel.Width = 350
$thresholdUnitLabel.TextAlign = "MiddleLeft"

$refreshBtn = New-Object System.Windows.Forms.Button
$refreshBtn.Text = "Refresh"
$refreshBtn.Location = New-Object System.Drawing.Point(645, 42)
$refreshBtn.Width = 90
$refreshBtn.Anchor = "Top,Right"

$treeView = New-Object System.Windows.Forms.TreeView
$treeView.Location = New-Object System.Drawing.Point(10, 75)
$treeView.Width = 725
$treeView.Height = 450
$treeView.Anchor = "Top,Bottom,Left,Right"
$treeView.Font = New-Object System.Drawing.Font("Consolas", 10)

$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Location = New-Object System.Drawing.Point(10, 535)
$statusLabel.Width = 725
$statusLabel.Anchor = "Bottom,Left,Right"
$statusLabel.Text = "Point at a folder or drive (e.g. C:\ or D:\Projects) and click Go."

$form.Controls.AddRange(@($pathBox, $browseBtn, $goBtn, $thresholdLabel, $thresholdInput, $thresholdUnitLabel, $refreshBtn, $treeView, $statusLabel))

# Each tree node's Tag holds a small object: @{ Path = <full path>; Name = <display name> }

function Add-DummyChild {
    param($Node)
    $dummy = New-Object System.Windows.Forms.TreeNode("loading...")
    $dummy.Tag = [pscustomobject]@{ Path = "__DUMMY__"; Name = "" }
    [void]$Node.Nodes.Add($dummy)
}

# Finds (or creates) the "Remaining Folders" aggregate node under a parent,
# used to bucket sibling folders whose size falls under the threshold.
function Get-AggregateNode {
    param($ParentNode)

    foreach ($n in $ParentNode.Nodes) {
        if ($n.Tag -and $n.Tag.IsAggregate) { return $n }
    }

    $tag = [pscustomobject]@{
        Path        = "__AGGREGATE__"
        Name        = "Remaining Folders"
        IsAggregate = $true
        Total       = [long]0
        Count       = 0
    }
    $node = New-Object System.Windows.Forms.TreeNode("Remaining Folders  -  0 B")
    $node.Tag = $tag
    $node.ForeColor = [System.Drawing.Color]::DimGray
    [void]$ParentNode.Nodes.Add($node)
    return $node
}

function New-RootNode {
    param([string]$Path)

    $treeView.Nodes.Clear()
    $tag = [pscustomobject]@{ Path = $Path; Name = $Path }
    $node = New-Object System.Windows.Forms.TreeNode($Path)
    $node.Tag = $tag
    [void]$treeView.Nodes.Add($node)
    Add-DummyChild -Node $node
    Start-SizeCalc -Node $node -Path $Path
    $statusLabel.Text = "Calculating size of $Path ..."
}

function Expand-Node {
    param($Node)

    if ($Node.Nodes.Count -eq 0) { return }
    $firstTag = $Node.Nodes[0].Tag
    if (-not $firstTag -or $firstTag.Path -ne "__DUMMY__") { return }  # already expanded

    $Node.Nodes.Clear()
    $parentPath = $Node.Tag.Path

    $subDirs = @()
    try {
        $subDirs = [System.IO.Directory]::EnumerateDirectories($parentPath) |
            Where-Object {
                try {
                    -not ([System.IO.File]::GetAttributes($_) -band [System.IO.FileAttributes]::ReparsePoint)
                } catch { $false }
            } | Sort-Object
    } catch {
        $errNode = New-Object System.Windows.Forms.TreeNode("(access denied)")
        [void]$Node.Nodes.Add($errNode)
        return
    }

    foreach ($dir in $subDirs) {
        $name = Split-Path -Path $dir -Leaf
        $tag = [pscustomobject]@{ Path = $dir; Name = $name }
        $child = New-Object System.Windows.Forms.TreeNode($name)
        $child.Tag = $tag
        [void]$Node.Nodes.Add($child)
        Add-DummyChild -Node $child
        Start-SizeCalc -Node $child -Path $dir
    }

    # Loose files directly inside this folder (not counted separately elsewhere,
    # just shown as an aggregate leaf so totals are visible at a glance).
    try {
        $looseTotal = [long]0
        foreach ($f in [System.IO.Directory]::EnumerateFiles($parentPath)) {
            try { $looseTotal += (New-Object System.IO.FileInfo($f)).Length } catch { }
        }
        if ($looseTotal -gt 0) {
            $filesNode = New-Object System.Windows.Forms.TreeNode("(files in this folder)  $(Format-Size $looseTotal)")
            [void]$Node.Nodes.Add($filesNode)
        }
    } catch { }

    if ($Node.Nodes.Count -eq 0) {
        $emptyNode = New-Object System.Windows.Forms.TreeNode("(empty)")
        [void]$Node.Nodes.Add($emptyNode)
    }
}

# Records the full paths of every currently-expanded real folder node, so a
# Refresh can put the tree back the way it was (as far as the folders still exist).
function Collect-ExpandedPaths {
    param($Node, $Set)

    if ($Node.IsExpanded -and $Node.Tag -and $Node.Tag.Path -and
        $Node.Tag.Path -ne "__DUMMY__" -and $Node.Tag.Path -ne "__AGGREGATE__") {
        [void]$Set.Add($Node.Tag.Path)
    }
    foreach ($child in $Node.Nodes) {
        Collect-ExpandedPaths -Node $child -Set $Set
    }
}

# Populates a node's children (if needed) and marks it expanded in the UI,
# without relying on the BeforeExpand event firing.
function Expand-NodeProgrammatically {
    param($Node)
    Expand-Node -Node $Node
    $Node.Expand()
}

# Walks a freshly (re)built tree and re-expands any node whose path was
# previously expanded, recursing into its children so nested expansions
# are restored too.
function Restore-Expansion {
    param($Node, $ExpandedPaths)

    if (-not $Node.Tag -or -not $Node.Tag.Path -or -not $ExpandedPaths.Contains($Node.Tag.Path)) {
        return
    }
    Expand-NodeProgrammatically -Node $Node
    foreach ($child in $Node.Nodes) {
        if ($child.Tag -and $child.Tag.Path -and
            $child.Tag.Path -ne "__DUMMY__" -and $child.Tag.Path -ne "__AGGREGATE__") {
            Restore-Expansion -Node $child -ExpandedPaths $ExpandedPaths
        }
    }
}

# ---------- events ----------

$browseBtn.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select a folder or drive to check"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $pathBox.Text = $dlg.SelectedPath
    }
})

$goBtn.Add_Click({
    $p = $pathBox.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($p) -or -not (Test-Path -LiteralPath $p -PathType Container)) {
        [System.Windows.Forms.MessageBox]::Show("Not a valid folder: $p", "Folder Size Checker") | Out-Null
        return
    }
    New-RootNode -Path $p
})

$refreshBtn.Add_Click({
    if ($treeView.Nodes.Count -eq 0) {
        $goBtn.PerformClick()
        return
    }

    $rootNode = $treeView.Nodes[0]
    $rootPath = $rootNode.Tag.Path

    $expandedPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    Collect-ExpandedPaths -Node $rootNode -Set $expandedPaths

    foreach ($entry in $script:pending) {
        try { $entry.PS.Stop() } catch { }
        try { $entry.PS.Dispose() } catch { }
    }
    $script:pending.Clear()

    New-RootNode -Path $rootPath
    Restore-Expansion -Node $treeView.Nodes[0] -ExpandedPaths $expandedPaths
    $statusLabel.Text = "Refreshing $rootPath ..."
})

$pathBox.Add_KeyDown({
    param($s, $e)
    if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        $goBtn.PerformClick()
    }
})

$treeView.Add_BeforeExpand({
    param($s, $e)
    Expand-Node -Node $e.Node
})

# Poll pending background size calculations and update node text as they finish.
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 250
$timer.Add_Tick({
    if ($script:pending.Count -eq 0) { return }
    $done = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $script:pending) {
        if ($entry.Async.IsCompleted) { $done.Add($entry) }
    }
    foreach ($entry in $done) {
        $bytes = [long]0
        try {
            $result = $entry.PS.EndInvoke($entry.Async)
            if ($result) { $bytes = [long]$result[0] }
        } catch { }
        $entry.PS.Dispose()
        $script:pending.Remove($entry) | Out-Null

        $node = $entry.Node
        $isRoot = ($node -eq $treeView.Nodes[0])
        $thresholdBytes = [long]($thresholdInput.Value * 1MB)

        if (-not $isRoot -and $bytes -lt $thresholdBytes -and $node.Parent) {
            $parent = $node.Parent
            $agg = Get-AggregateNode -ParentNode $parent
            $agg.Tag.Total += $bytes
            $agg.Tag.Count += 1
            $agg.Text = "Remaining Folders ($($agg.Tag.Count) below $(Format-Size $thresholdBytes))  -  $(Format-Size $agg.Tag.Total)"
            [void]$parent.Nodes.Remove($node)
        } else {
            $node.Text = "$($node.Tag.Name)  -  $(Format-Size $bytes)"
            if ($isRoot) {
                $statusLabel.Text = "Total size of $($node.Tag.Path): $(Format-Size $bytes)"
            }
        }
    }
})
$timer.Start()

$form.Add_FormClosing({
    $timer.Stop()
    foreach ($entry in $script:pending) {
        try { $entry.PS.Stop() } catch { }
        try { $entry.PS.Dispose() } catch { }
    }
})

# ---------- go ----------

[System.Windows.Forms.Application]::EnableVisualStyles()
$form.Add_Shown({ $form.Activate() })
[void]$form.ShowDialog()
