# The shared psake/.github PublishModule.yml workflow calls
# ./build.ps1 -Task Publish. These tests lock that contract so a rename of
# the Gallery publish step cannot silently break publishing.
Describe 'build.ps1 steps' {
    BeforeAll {
        $buildPath = Join-Path -Path $PSScriptRoot -ChildPath '..\build.ps1'
        $tokens = $null
        $errors = $null
        $script:buildAst = [System.Management.Automation.Language.Parser]::ParseFile(
            (Resolve-Path -Path $buildPath).Path,
            [ref]$tokens,
            [ref]$errors
        )
        $script:parseErrors = $errors
        $script:functions = $script:buildAst.FindAll(
            { param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] },
            $false
        )
    }

    It 'Parses without errors' {
        $script:parseErrors | Should -BeNullOrEmpty
    }

    It 'Defines a Publish step that depends on PublishPSGallery' {
        $publish = $script:functions | Where-Object { $_.Name -eq 'Publish' }
        $publish | Should -Not -BeNullOrEmpty
        $dependsOn = $publish.Body.ParamBlock.Attributes |
            Where-Object { $_.TypeName.Name -eq 'DependsOn' }
        $dependsOn | Should -Not -BeNullOrEmpty
        $dependsOn.PositionalArguments.Value | Should -Contain 'PublishPSGallery'
    }

    It 'Defines PublishPSGallery' {
        $script:functions.Name | Should -Contain 'PublishPSGallery'
    }
}
