# PS2EXE 封装后 PowerShell 中文界面乱码：已验证解决方案

本文记录一次真实排查并经用户 Windows 环境实际封装验证通过的问题，供遇到相同情况的人直接参考。

## 一、问题现象

- 原始 PowerShell（`.ps1`）直接运行时，WinForms 窗口标题、按钮、标签、表格列名等中文显示正常。
- 使用 PS2EXE 封装成 EXE 后，界面中的中文出现乱码。
- 问题集中在封装后的 GUI 界面文字，不代表扫描逻辑或原始脚本本身有问题。

## 二、排查结论

仅仅把整个脚本反复转换成 UTF-8 BOM 或 UTF-16LE，并不能保证解决该问题。本次测试中，这些单纯的编码转换没有解决封装后中文界面乱码。

最终有效的办法是：**不要让 PS2EXE 直接处理含中文源码的原始脚本，而是让它封装一个纯 ASCII 的 Base64 包装脚本。**

## 三、已实机验证的解决原理

1. 读取原始中文 PowerShell 脚本的完整内容。
2. 将源码按 UTF-8 编码转换成字节，再将字节转换成 Base64 字符串。
3. 把 Base64 字符串写入一个只包含 ASCII 字符的包装脚本。
4. PS2EXE 只封装这个 ASCII 包装脚本。
5. EXE 启动后，包装脚本使用 `[Convert]::FromBase64String()` 还原字节，再用 UTF-8 解码源码。
6. 使用 `[scriptblock]::Create()` 创建脚本块并执行还原后的原始脚本。

核心代码结构如下（省略实际 Base64 数据）：

```powershell
$__payload = '这里放原始脚本的 Base64 字符串'
$__source = [System.Text.Encoding]::UTF8.GetString(
    [System.Convert]::FromBase64String($__payload)
)
. ([scriptblock]::Create($__source))
```

Base64 字符串只使用 ASCII 字符，因此包装脚本本身不包含需要 PS2EXE 直接解析的中文源码字面量。运行时再按 UTF-8 还原原始脚本。

**本次验证结果：** 用户先确认英文版 EXE 界面正常，随后使用该 ASCII-only Base64 包装方案重新封装，明确反馈“这次中文也成功了”。因此这是已经实测成功的解决办法，而不是未经验证的猜测。

## 四、可直接复制的完整封装命令

以下命令适用于本次测试项目。请在同一个 Windows PowerShell 窗口中整段执行：

```powershell
# 1. 进入工作目录
Set-Location "C:\Users\PC\Desktop\wowexe\in\cn"

# 2. 仅对当前 PowerShell 进程临时放宽脚本执行策略
#    关闭此窗口后设置自动失效，不会永久修改系统策略
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

# 3. 手动导入 PS2EXE 模块，避免模块自动加载被执行策略阻止
Import-Module ps2exe -Force -ErrorAction Stop

# 4. 检查封装命令是否可用
Get-Command Invoke-PS2EXE -ErrorAction Stop

# 5. 下载已经验证成功的 ASCII-only Base64 包装脚本
$Url = "https://raw.githubusercontent.com/freemya/cbdluaxml/main/%E4%B8%AD%E6%96%87%E8%AF%8D%E6%9D%A1%E6%89%AB%E6%8F%8F%E5%99%A8-UTF8%E5%B0%81%E8%A3%85%E6%B5%8B%E8%AF%95.ps1"
$InputFile = ".\中文词条扫描器-UTF8封装测试.ps1"
$OutputFile = ".\中文词条扫描器-UTF8测试.exe"

Invoke-WebRequest -Uri $Url -OutFile $InputFile -UseBasicParsing

# 6. 确认包装脚本已下载
if (!(Test-Path $InputFile)) {
    throw "下载失败：找不到封装脚本。"
}

# 7. 封装为无控制台窗口的 EXE
Invoke-PS2EXE -inputFile $InputFile -outputFile $OutputFile -noConsole

# 8. 检查 EXE 是否生成
if (Test-Path $OutputFile) {
    Write-Host ""
    Write-Host "封装成功！" -ForegroundColor Green
    Write-Host "EXE 路径：$((Resolve-Path $OutputFile).Path)"
} else {
    throw "EXE 未生成，请检查上面的错误信息。"
}
```

## 五、每次都要执行的模块加载步骤

如果出现：

```text
Invoke-PS2EXE : 在模块“ps2exe”中找到“Invoke-PS2EXE”命令，但无法加载该模块。
CouldNotAutoloadMatchingModule
```

通常是当前 PowerShell 会话的执行策略阻止了模块脚本加载。先执行：

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
Import-Module ps2exe -Force
Get-Command -Module ps2exe
```

然后再执行封装命令。**每次新开 PowerShell 窗口，都需要重新执行这几步。** `Scope Process` 只影响当前进程，不是永久修改系统策略。

如果 `Import-Module ps2exe` 本身提示找不到模块，则说明当前环境可能没有安装 PS2EXE；这与执行策略问题不同，应先安装模块再导入。

## 六、注意事项

- 保留原始中文 `.ps1` 文件，不要为了封装而覆盖或破坏原始文件。
- 不要修改扫描逻辑、中文字段名、分类值或报告数据结构来绕过界面乱码。
- 每次原始脚本更新后，应从最新原始脚本重新生成 Base64 包装脚本，再进行封装；不要长期使用旧包装脚本，否则 EXE 可能仍是旧版本。
- `-noConsole` 只控制是否显示控制台窗口，不是本次中文乱码的修复手段。
- 本文中的下载地址和命令是本次测试项目的实例；其他项目需要将工作目录、输入文件和输出文件替换成自己的实际路径。
- 本方案已在本次项目中由用户实际封装并确认中文 GUI 显示正常，但不同 PowerShell 脚本、模块和运行环境仍应自行测试。

## 七、本次验证文件

- 仓库： https://github.com/freemya/cbdluaxml
- 已验证包装脚本：[`中文词条扫描器-UTF8封装测试.ps1`](https://github.com/freemya/cbdluaxml/blob/main/中文词条扫描器-UTF8封装测试.ps1)
- 包装脚本 Raw 地址：https://raw.githubusercontent.com/freemya/cbdluaxml/main/%E4%B8%AD%E6%96%87%E8%AF%8D%E6%9D%A1%E6%89%AB%E6%8F%8F%E5%99%A8-UTF8%E5%B0%81%E8%A3%85%E6%B5%8B%E8%AF%95.ps1

---
**结论：** 对于本次“PS1 直接运行中文正常、PS2EXE 封装后 GUI 中文乱码”的情况，使用纯 ASCII 的 Base64 包装脚本，并在 EXE 运行时按 UTF-8 还原原始源码，是已由实际用户测试通过的解决方案。
