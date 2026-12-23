
#requires -version 5.1
# ============================================================
# 中文词条批量扫描器
# Windows 10 / PowerShell 5.1
# 扫描 DBC / LUA / XML
# ============================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

[System.Windows.Forms.Application]::EnableVisualStyles()

$script:Results = New-Object System.Collections.Generic.List[object]
$script:Errors = New-Object System.Collections.Generic.List[object]
$script:StopScan = $false
$script:ReportPath = $null

# ------------------------------------------------------------
# 基础函数
# ------------------------------------------------------------

function Has-Chinese {
    param([string]$Text)

    return $Text -match '[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]'
}

function Add-Result {
    param(
        [string]$File,
        [string]$Type,
        [string]$Text,
        [int]$Line,
        [string]$Source
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return
    }

    $Text = $Text.Trim()

    if ($Text.Length -gt 500) {
        return
    }

    if ($Text -match '^[\d\s\W_]+$') {
        return
    }

    $category = if (Has-Chinese $Text) {
        '已有中文'
    }
    else {
        '英文待核查'
    }

    $script:Results.Add(
        [PSCustomObject]@{
            文件 = $File
            类型 = $Type
            行号 = $Line
            分类 = $category
            词条 = $Text
            来源 = $Source
        }
    ) | Out-Null
}

# ------------------------------------------------------------
# 文本文件编码读取
# ------------------------------------------------------------

function Read-TextFile {
    param([string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)

    if ($bytes.Length -eq 0) {
        return ''
    }

    if ($bytes.Length -ge 3 -and
        $bytes[0] -eq 239 -and
        $bytes[1] -eq 187 -and
        $bytes[2] -eq 191) {

        return [System.Text.Encoding]::UTF8.GetString(
            $bytes, 3, $bytes.Length - 3
        )
    }

    if ($bytes.Length -ge 2 -and
        $bytes[0] -eq 255 -and
        $bytes[1] -eq 254) {

        return [System.Text.Encoding]::Unicode.GetString(
            $bytes, 2, $bytes.Length - 2
        )
    }

    if ($bytes.Length -ge 2 -and
        $bytes[0] -eq 254 -and
        $bytes[1] -eq 255) {

        return [System.Text.Encoding]::BigEndianUnicode.GetString(
            $bytes, 2, $bytes.Length - 2
        )
    }

    try {
        $encoding = New-Object System.Text.UTF8Encoding($false, $true)
        return $encoding.GetString($bytes)
    }
    catch {
        return [System.Text.Encoding]::Default.GetString($bytes)
    }
}

# ------------------------------------------------------------
# LUA / XML 扫描
# ------------------------------------------------------------

function Scan-TextFile {
    param(
        [string]$Path,
        [string]$Type
    )

    $content = Read-TextFile $Path

    $lines = $content -split "`r?`n"

    for ($i = 0; $i -lt $lines.Length; $i++) {

        if ($script:StopScan) {
            return
        }

        $line = $lines[$i]

        # 双引号字符串
        $doublePattern = '"((?:\\.|[^"\\])*)"'

        foreach ($m in [regex]::Matches(
            $line,
            $doublePattern
        )) {

            $value = $m.Groups[1].Value

            $value = $value -replace '\\n', ' '
            $value = $value -replace '\\t', ' '

            Add-Result `
                -File $Path `
                -Type $Type `
                -Text $value `
                -Line ($i + 1) `
                -Source '双引号字符串'
        }

        # 单引号字符串
        $singlePattern = "'((?:\\.|[^'\\])*)'"

        foreach ($m in [regex]::Matches(
            $line,
            $singlePattern
        )) {

            $value = $m.Groups[1].Value

            $value = $value -replace '\\n', ' '
            $value = $value -replace '\\t', ' '

            Add-Result `
                -File $Path `
                -Type $Type `
                -Text $value `
                -Line ($i + 1) `
                -Source '单引号字符串'
        }

        # 行内中文
        if (Has-Chinese $line) {

            $plain = [regex]::Replace(
                $line,
                '<[^>]+>',
                ' '
            )

            Add-Result `
                -File $Path `
                -Type $Type `
                -Text $plain `
                -Line ($i + 1) `
                -Source '行内中文'
        }

        # XML 标签文本
        if ($Type -eq 'XML') {

            $xmlPattern = '>([^<>]+)<'

            foreach ($m in [regex]::Matches(
                $line,
                $xmlPattern
            )) {

                Add-Result `
                    -File $Path `
                    -Type $Type `
                    -Text $m.Groups[1].Value `
                    -Line ($i + 1) `
                    -Source 'XML标签文本'
            }
        }
    }
}

# ------------------------------------------------------------
# DBC 扫描
# ------------------------------------------------------------

function Scan-DBC {
    param([string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)

    if ($bytes.Length -lt 20) {
        return
    }

    $magic = [System.Text.Encoding]::ASCII.GetString(
        $bytes, 0, 4
    )

    $records = [BitConverter]::ToUInt32($bytes, 4)
    $fields = [BitConverter]::ToUInt32($bytes, 8)
    $recordSize = [BitConverter]::ToUInt32($bytes, 12)
    $stringSize = [BitConverter]::ToUInt32($bytes, 16)

    # WDBC 标准结构
    if ($magic -eq 'WDBC') {

        $start = 20L + (
            [long]$records * [long]$recordSize
        )

        $end = $start + [long]$stringSize

        if ($start -ge 20 -and
            $end -le $bytes.Length -and
            $stringSize -gt 0) {

            $buffer = New-Object byte[] $stringSize

            [Array]::Copy(
                $bytes,
                [int]$start,
                $buffer,
                0,
                [int]$stringSize
            )

            $offset = 0

            while ($offset -lt $buffer.Length) {

                $next = $offset

                while ($next -lt $buffer.Length -and
                    $buffer[$next] -ne 0) {

                    $next++
                }

                $length = $next - $offset

                if ($length -gt 0) {

                    $text = [System.Text.Encoding]::UTF8.GetString(
                        $buffer,
                        $offset,
                        $length
                    )

                    Add-Result `
                        -File $Path `
                        -Type 'DBC' `
                        -Text $text `
                        -Line 0 `
                        -Source 'WDBC字符串区'
                }

                $offset = $next + 1
            }

            return
        }
    }

    # 非标准 DBC：二进制 ASCII 提取
    $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)

    foreach ($m in [regex]::Matches(
        $ascii,
        '[\x20-\x7E]{3,}'
    )) {

        Add-Result `
            -File $Path `
            -Type 'DBC' `
            -Text $m.Value `
            -Line 0 `
            -Source '二进制ASCII候选'
    }

    # UTF-8 中文候选
    $utf = [System.Text.Encoding]::UTF8.GetString($bytes)

    foreach ($m in [regex]::Matches(
        $utf,
        '[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF][^\x00]{0,100}'
    )) {

        Add-Result `
            -File $Path `
            -Type 'DBC' `
            -Text $m.Value `
            -Line 0 `
            -Source '二进制UTF8候选'
    }
}

# ------------------------------------------------------------
# 创建窗口
# ------------------------------------------------------------

$form = New-Object System.Windows.Forms.Form

$form.Text = '中文词条批量扫描器'
$form.Size = New-Object System.Drawing.Size(1100, 720)
$form.MinimumSize = New-Object System.Drawing.Size(900, 600)
$form.StartPosition = 'CenterScreen'

$form.Font = New-Object System.Drawing.Font(
    'Microsoft YaHei UI',
    9
)

# 扫描目录
$label = New-Object System.Windows.Forms.Label
$label.Text = '扫描目录：'
$label.Location = New-Object System.Drawing.Point(20, 20)
$label.AutoSize = $true
$form.Controls.Add($label)

$pathBox = New-Object System.Windows.Forms.TextBox
$pathBox.Location = New-Object System.Drawing.Point(105, 17)
$pathBox.Size = New-Object System.Drawing.Size(800, 25)
$pathBox.Anchor = 'Top,Left,Right'
$pathBox.Text = 'C:\Users\PC\Desktop\wowexe\in\cn'
$form.Controls.Add($pathBox)

# 浏览按钮
$browseButton = New-Object System.Windows.Forms.Button
$browseButton.Text = '浏览'
$browseButton.Location = New-Object System.Drawing.Point(920, 15)
$browseButton.Size = New-Object System.Drawing.Size(140, 30)
$browseButton.Anchor = 'Top,Right'
$form.Controls.Add($browseButton)

$browseButton.Add_Click({

    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog

    $dialog.Description = '选择要扫描的文件夹'

    if (Test-Path $pathBox.Text) {
        $dialog.SelectedPath = $pathBox.Text
    }

    if ($dialog.ShowDialog() -eq 'OK') {
        $pathBox.Text = $dialog.SelectedPath
    }
})

# 文件进度
$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Location = New-Object System.Drawing.Point(20, 60)
$progress.Size = New-Object System.Drawing.Size(1040, 22)
$progress.Anchor = 'Top,Left,Right'
$form.Controls.Add($progress)

# 状态
$status = New-Object System.Windows.Forms.Label
$status.Location = New-Object System.Drawing.Point(20, 90)
$status.Size = New-Object System.Drawing.Size(1040, 25)
$status.Anchor = 'Top,Left,Right'
$status.Text = '准备就绪'
$form.Controls.Add($status)

# 结果表格
$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(20, 125)
$grid.Size = New-Object System.Drawing.Size(1040, 490)
$grid.Anchor = 'Top,Bottom,Left,Right'
$grid.ReadOnly = $true
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.AutoSizeColumnsMode = 'Fill'
$grid.SelectionMode = 'FullRowSelect'
$grid.MultiSelect = $false
$form.Controls.Add($grid)

# 开始扫描
$scanButton = New-Object System.Windows.Forms.Button
$scanButton.Text = '开始扫描'
$scanButton.Location = New-Object System.Drawing.Point(20, 635)
$scanButton.Size = New-Object System.Drawing.Size(130, 35)
$scanButton.Anchor = 'Bottom,Left'
$form.Controls.Add($scanButton)

# 停止扫描
$stopButton = New-Object System.Windows.Forms.Button
$stopButton.Text = '停止扫描'
$stopButton.Location = New-Object System.Drawing.Point(160, 635)
$stopButton.Size = New-Object System.Drawing.Size(110, 35)
$stopButton.Anchor = 'Bottom,Left'
$stopButton.Enabled = $false
$form.Controls.Add($stopButton)

# 打开报告
$openButton = New-Object System.Windows.Forms.Button
$openButton.Text = '打开报告目录'
$openButton.Location = New-Object System.Drawing.Point(920, 635)
$openButton.Size = New-Object System.Drawing.Size(140, 35)
$openButton.Anchor = 'Bottom,Right'
$openButton.Enabled = $false
$form.Controls.Add($openButton)

# 停止操作
$stopButton.Add_Click({

    $script:StopScan = $true

    $status.Text = '正在停止扫描...'
})

# 打开报告
$openButton.Add_Click({

    if ($script:ReportPath -and
        (Test-Path $script:ReportPath)) {

        Start-Process explorer.exe $script:ReportPath
    }
})

# ------------------------------------------------------------
# 扫描主程序
# ------------------------------------------------------------

$scanButton.Add_Click({

    $root = $pathBox.Text.Trim()

    if (-not (Test-Path -LiteralPath $root -PathType Container)) {

        [System.Windows.Forms.MessageBox]::Show(
            '扫描目录不存在，请检查路径。',
            '错误',
            'OK',
            'Error'
        ) | Out-Null

        return
    }

    $scanButton.Enabled = $false
    $stopButton.Enabled = $true
    $openButton.Enabled = $false

    $script:StopScan = $false

    $script:Results.Clear()
    $script:Errors.Clear()

    $grid.DataSource = $null

    try {

        $status.Text = '正在枚举文件...'
        $form.Refresh()

        $files = @(
            Get-ChildItem `
                -LiteralPath $root `
                -Recurse `
                -File `
                -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Extension.ToLowerInvariant() -in
                '.dbc', '.lua', '.xml'
            }
        )

        $total = $files.Count

        if ($total -eq 0) {

            $status.Text = '没有找到 DBC、LUA、XML 文件。'

            return
        }

        $progress.Minimum = 0
        $progress.Maximum = $total
        $progress.Value = 0

        for ($i = 0; $i -lt $total; $i++) {

            if ($script:StopScan) {
                break
            }

            $file = $files[$i]

            $status.Text = "扫描 $($i + 1)/$total ：$($file.Name)"

            $form.Refresh()

            try {

                switch ($file.Extension.ToLowerInvariant()) {

                    '.dbc' {
                        Scan-DBC $file.FullName
                    }

                    '.lua' {
                        Scan-TextFile $file.FullName 'LUA'
                    }

                    '.xml' {
                        Scan-TextFile $file.FullName 'XML'
                    }
                }
            }
            catch {

                $script:Errors.Add(
                    [PSCustomObject]@{
                        文件 = $file.FullName
                        错误 = $_.Exception.Message
                    }
                ) | Out-Null
            }

            $progress.Value = $i + 1
        }

        # ----------------------------------------------------
        # 生成报告
        # ----------------------------------------------------

        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'

        $out = Join-Path $root (
            '_中文词条扫描报告_' + $stamp
        )

        New-Item `
            -ItemType Directory `
            -Path $out `
            -Force | Out-Null

        $all = @($script:Results)

        # 全部词条
        $all | Export-Csv `
            -LiteralPath (Join-Path $out '全部词条.csv') `
            -NoTypeInformation `
            -Encoding UTF8

        # 中文
        @(
            $all | Where-Object {
                $_.分类 -eq '已有中文'
            }
        ) | Export-Csv `
            -LiteralPath (Join-Path $out '已有中文词条.csv') `
            -NoTypeInformation `
            -Encoding UTF8

        # 英文
        @(
            $all | Where-Object {
                $_.分类 -eq '英文待核查'
            }
        ) | Export-Csv `
            -LiteralPath (Join-Path $out '英文待核查词条.csv') `
            -NoTypeInformation `
            -Encoding UTF8

        # 文件读取异常
        if ($script:Errors.Count -gt 0) {

            $script:Errors | Export-Csv `
                -LiteralPath (Join-Path $out '读取异常.csv') `
                -NoTypeInformation `
                -Encoding UTF8
        }

        # 统计
        $zhCount = @(
            $all | Where-Object {
                $_.分类 -eq '已有中文'
            }
        ).Count

        $enCount = @(
            $all | Where-Object {
                $_.分类 -eq '英文待核查'
            }
        ).Count

        $stats = @"
扫描目录：$root
扫描文件数量：$total
提取词条数量：$($all.Count)
已有中文：$zhCount
英文待核查：$enCount
读取异常：$($script:Errors.Count)
是否中途停止：$script:StopScan
扫描时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
"@

        $stats | Set-Content `
            -LiteralPath (Join-Path $out '扫描统计.txt') `
            -Encoding UTF8

        # HTML
        $html = $all | ConvertTo-Html `
            -Title '中文词条扫描报告' `
            -PreContent "<h2>中文词条扫描报告</h2><pre>$stats</pre>"

        $html | Set-Content `
            -LiteralPath (Join-Path $out '扫描报告.html') `
            -Encoding UTF8

        $script:ReportPath = $out

        # 表格最多显示 3000 条，完整数据在 CSV
        $grid.DataSource = @(
            $all | Select-Object -First 3000
        )

        $status.Text = "扫描完成！文件：$total | 词条：$($all.Count) | 中文：$zhCount | 英文待核查：$enCount"

        $openButton.Enabled = $true
    }
    catch {

        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message,
            '扫描失败',
            'OK',
            'Error'
        ) | Out-Null

        $status.Text = '扫描失败：' + $_.Exception.Message
    }
    finally {

        $scanButton.Enabled = $true
        $stopButton.Enabled = $false
    }
})

# ------------------------------------------------------------
# 显示窗口
# ------------------------------------------------------------

[void]$form.ShowDialog()
