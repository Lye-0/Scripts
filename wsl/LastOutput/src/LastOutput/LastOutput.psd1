@{
    RootModule = 'LastOutput.psm1'
    ModuleVersion = '0.1.1'
    GUID = '57d66b47-7a99-4b32-99fb-f68876ddc20b'
    Author = 'Lye-0'
    Description = 'Reuse previous command output in interactive Linux PowerShell 7 (WSL).'
    PowerShellVersion = '7.2'
    CompatiblePSEditions = @('Core')
    FunctionsToExport = @('last','Out-Default')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('lo')
    PrivateData = @{ PSData = @{ Tags = @('Linux','WSL','PowerShell','PSReadLine') } }
}
