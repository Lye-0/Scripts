@{
    RootModule = 'LastOutput.psm1'
    ModuleVersion = '0.2.1'
    GUID = 'b8ec504c-f16b-4b97-b530-8d6ec35f6d21'
    Author = 'Lye-0'
    Description = 'Reuse previous command output in interactive Windows PowerShell 7.'
    PowerShellVersion = '7.2'
    CompatiblePSEditions = @('Core')
    FunctionsToExport = @('last','Out-Default','PSConsoleHostReadLine')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('lo')
    PrivateData = @{ PSData = @{ Tags = @('Windows','PowerShell','PSReadLine') } }
}
