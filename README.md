# AD20 立创选器件

这是 Altium Designer 20 的立创器件选型脚本。可按型号、关键词和立创编号查找器件，在本地保存原理图符号与 PCB 封装，并将立创商品编号写入原理图元件参数，供 BOM 导出使用。

## 查询顺序

插件优先查询国内立创商城。完整 C 料号可通过立创 EDA 补查国内商品 ID。国内查询无匹配或暂时不可用时回退到 JLCSearch，完整料号还可补查 EasyEDA。支持直接输入国内商城商品链接。查询列表中的库存为贴片库存快照。

## 安装

将仓库完整下载到本地。保存并关闭 AD20，双击 `Install.bat`。安装完成后打开 PCB 工程中的原理图，通过「帮助」右侧的「立创选器件」打开选型窗口。

项目自带原理图库、PCB 封装库和 4 个器件的索引。安装器会保留同一位置上已有的完整库。遇到多个 AD 配置目录、需要改安装路径或需要回滚时，可按 [安装说明](安装说明.md) 操作。

## 源码

- [AD 脚本](payload/plugin/PickerDialog.pas)和[选型窗口](payload/plugin/PickerDialog.dfm)位于 `payload/plugin`。
- [在线目录查询](payload/plugin/LcscCatalog.cs)和[专用器件库写入](payload/plugin/SelectedLibrary.cs)由 C# 辅助程序负责。构建时可在仓库根目录的 Windows PowerShell 中运行以下命令。

```powershell
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $compiler /nologo /optimize+ /target:winexe /r:System.Web.Extensions.dll /out:payload\plugin\LcscCatalog.exe payload\plugin\LcscCatalog.cs payload\plugin\SelectedLibrary.cs
```

`Install.ps1` 会在安装过程中将 AD 脚本中的 `{LCSC_INSTALL_DIRECTORY}` 替换成实际路径。测试脚本时先通过安装器生成本机版本。

模型转换使用 [npnp by Ref42](https://github.com/ref42/npnp)。随仓库提供原版转换工具及其[非商业使用许可](payload/plugin/tools/npnp/v3.1.0/LICENSE)。
