BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSupport.ps1')
    . (Join-Path $PSScriptRoot '..\Invoke-ApimKeyRotation.ps1')
}

Describe 'User-targeted rotation' {
    BeforeEach {
        $script:service = New-TestService
        $script:folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:folder | Out-Null
        $script:inputPath = Join-Path $script:folder "$($script:service.Name)-RotationKeyUsers.csv"
        $script:posts = [System.Collections.Generic.List[string]]::new()
        $script:users = @(
            [pscustomobject]@{ name = 'u1'; properties = [pscustomobject]@{ firstName = 'Jane'; lastName = 'Doe'; email = 'jane@example.com'; note = $script:NoteCanary } },
            [pscustomobject]@{ name = 'u2'; properties = [pscustomobject]@{ firstName = 'John'; lastName = 'Doe'; email = 'john@example.com'; note = '' } },
            [pscustomobject]@{ name = 'u3'; properties = [pscustomobject]@{ firstName = 'Mary'; lastName = 'Doe'; email = 'mary@example.com'; note = '' } }
        )
        $script:inventory = [pscustomobject]@{ Subscriptions = @(
            [pscustomobject]@{ Sid = 's1'; DisplayName = 'Jane active'; State = 'active'; OwnerId = "$($script:service.Id)/users/u1" },
            [pscustomobject]@{ Sid = 's2'; DisplayName = 'Jane inactive'; State = 'suspended'; OwnerId = "$($script:service.Id)/users/u1" },
            [pscustomobject]@{ Sid = 's3'; DisplayName = 'John'; State = 'active'; OwnerId = '/users/u2' },
            [pscustomobject]@{ Sid = 's4'; DisplayName = 'Mary'; State = 'active'; OwnerId = '/users/u3' },
            [pscustomobject]@{ Sid = 's5'; DisplayName = 'Unowned'; State = 'active'; OwnerId = '' },
            [pscustomobject]@{ Sid = 'master'; DisplayName = 'Built-in all-access subscription'; State = 'active'; OwnerId = '/users/u1' },
            [pscustomobject]@{ Sid = 's6'; DisplayName = 'Unknown'; State = 'active'; OwnerId = '/users/missing' }
        ) }
        $script:currentSubs = @($script:inventory.Subscriptions | ForEach-Object {
            [pscustomobject]@{ name = $_.Sid; properties = [pscustomobject]@{ state = $_.State; ownerId = $_.OwnerId } }
        })
        Mock Invoke-AzRestMethod { throw 'SAFETY: no Azure calls' }
        Mock Get-AzContext { [pscustomobject]@{ Account = [pscustomobject]@{ Id = 'tester@example.com' } } }
        Mock Add-RotationLogRow { }
        Mock Invoke-ApimRequest {
            if ($Method -eq 'POST') { $script:posts.Add($Path); return }
            if ($Path -match '/subscriptions\?') { return $script:currentSubs }
            $script:users
        }
        function script:Write-UserList($Rows) {
            $Rows | Export-Csv -LiteralPath $script:inputPath -NoTypeInformation -Encoding utf8
        }
        function script:UserRow($Name, $Email, $Inclusion, $ServiceId = $script:service.Id) {
            [pscustomobject]@{ ApimServiceId = $ServiceId; UserName = $Name; EmailAddress = $Email; Inclusion = $Inclusion }
        }
    }

    It 'selects only included active owned subscriptions and classifies skipped subscriptions' {
        Write-UserList @((UserRow 'Jane Doe' 'JANE@example.com' 'included'), (UserRow 'John Doe' 'john@example.com' 'excluded'))
        $plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        @($plan.Selected.Sid) | Should -Be @('s1')
        foreach ($category in 'included', 'excluded', 'unlisted', 'inactive', 'unowned', 'built-in', 'unresolved owner') {
            @($plan.Report | Where-Object Category -eq $category).Count | Should -Be 1
        }
        ($plan | ConvertTo-Json -Depth 10) | Should -Not -Match $script:NoteCanary
    }

    It 'skips invalid entries independently without selecting ambiguous or mismatched users' {
        Write-UserList @(
            (UserRow 'Jane Doe' 'jane@example.com' 'included'),
            (UserRow 'Wrong Name' 'john@example.com' 'included'),
            (UserRow 'Mary Doe' 'mary@example.com' 'included' '/wrong/service')
        )
        $plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        @($plan.Selected.Sid) | Should -Be @('s1')
        $plan.Exceptions.Count | Should -Be 2
        @($plan.Report | Where-Object Category -eq 'unlisted').Count | Should -Be 2
    }

    It 'does not select any user with duplicate conflicting entries' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'), (UserRow 'Jane Doe' 'JANE@example.com' 'excluded'))
        $plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        $plan.Selected.Count | Should -Be 0
        $plan.Exceptions.Count | Should -Be 2
    }

    It 'fails safely when the input file is missing or has missing columns' {
        { Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder } | Should -Throw '*not found*'
        [pscustomobject]@{ UserName = 'Jane' } | Export-Csv -LiteralPath $script:inputPath -NoTypeInformation
        { Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder } | Should -Throw '*missing column*'
    }

    It 'rotates both keys for the selected snapshot without prompting for individual subscriptions' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'))
        $plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        Invoke-KeyRotation -Service $script:service -RotateKey All -TargetSubscriptions $plan.Selected -Confirm:$false | Out-Null
        $script:posts.Count | Should -Be 2
        @($script:posts | Where-Object { $_ -match '/subscriptions/s1/regenerate(Primary|Secondary)Key' }).Count | Should -Be 2
    }

    It 'simulates both selected keys without sending POST requests' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'))
        $plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        $result = @(Invoke-KeyRotation -Service $script:service -RotateKey All -TargetSubscriptions $plan.Selected -WhatIf)
        $script:posts.Count | Should -Be 0
        @($result | Where-Object Result -eq 'simulated').Count | Should -Be 2
    }

    It 'skips a selected subscription if its owner changes after approval' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'))
        $plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        $script:currentSubs[0].properties.ownerId = '/users/u2'
        $result = @(Invoke-KeyRotation -Service $script:service -RotateKey All -TargetSubscriptions $plan.Selected -Confirm:$false)
        $script:posts.Count | Should -Be 0
        $result[0].Result | Should -Be 'skipped'
    }

    It 'approves once for the service and rotates exactly the displayed selection' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'))
        $script:plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        $script:answers = [System.Collections.Generic.Queue[string]]::new()
        $script:answers.Enqueue('y')
        $script:answers.Enqueue('n')
        Mock Connect-AzAccount { }
        Mock Get-AzAccessToken { }
        Mock Get-AzureSubscriptionList { [pscustomobject]@{ subscriptionId = 'sub'; displayName = 'Azure' } }
        Mock Select-AzureSubscription { [pscustomobject]@{ subscriptionId = 'sub'; displayName = 'Azure' } }
        Mock Get-ApimServices { $script:service }
        Mock Get-ApimInventory { $script:inventory }
        Mock Get-UserTargetPlan { $script:plan }
        Mock Read-Host { $script:answers.Dequeue() }
        $out = Join-Path $script:folder 'reports'
        $code = Invoke-ApimKeyRotationMain -UserTargeted -OutputRoot $out -Confirm
        $code | Should -Be 0
        $script:posts.Count | Should -Be 2
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like 'Rotate both keys*' }
        Should -Invoke Read-Host -Times 2 -Exactly
        Should -Invoke Add-RotationLogRow -Times 1 -Exactly -ParameterFilter { $Row.EventType -eq 'decision' -and $Row.Decision -eq 'approved' }
        Should -Invoke Add-RotationLogRow -Times 2 -Exactly -ParameterFilter { $Row.EventType -eq 'action' -and $Row.Result -eq 'rotated' }
        $report = Get-ChildItem -Path $out -Recurse -Filter user-targeting-report.md | Select-Object -First 1
        $text = Get-Content -LiteralPath $report.FullName -Raw
        $text | Should -Match '### unowned'
        $text | Should -Match '### built-in'
        $text | Should -Match '### unlisted'
        $text | Should -Not -Match $script:NoteCanary
    }

    It 'does not rotate when service approval is declined' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'))
        $script:plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        Mock Connect-AzAccount { }
        Mock Get-AzAccessToken { }
        Mock Get-AzureSubscriptionList { [pscustomobject]@{ subscriptionId = 'sub'; displayName = 'Azure' } }
        Mock Select-AzureSubscription { [pscustomobject]@{ subscriptionId = 'sub'; displayName = 'Azure' } }
        Mock Get-ApimServices { $script:service }
        Mock Get-ApimInventory { $script:inventory }
        Mock Get-UserTargetPlan { $script:plan }
        Mock Read-Host { 'n' }
        Invoke-ApimKeyRotationMain -UserTargeted -OutputRoot (Join-Path $script:folder 'reports') -Confirm:$false | Should -Be 0
        $script:posts.Count | Should -Be 0
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like 'Rotate both keys*' }
    }

    It 'requires service approval under WhatIf but never sends a POST' {
        Write-UserList @((UserRow 'Jane Doe' 'jane@example.com' 'included'))
        $script:plan = Get-UserTargetPlan -Service $script:service -Inventory $script:inventory -InputFolder $script:folder
        Mock Connect-AzAccount { }
        Mock Get-AzAccessToken { }
        Mock Get-AzureSubscriptionList { [pscustomobject]@{ subscriptionId = 'sub'; displayName = 'Azure' } }
        Mock Select-AzureSubscription { [pscustomobject]@{ subscriptionId = 'sub'; displayName = 'Azure' } }
        Mock Get-ApimServices { $script:service }
        Mock Get-ApimInventory { $script:inventory }
        Mock Get-UserTargetPlan { $script:plan }
        Mock Read-Host { if ($Prompt -like 'Rotate both keys*') { 'y' } else { 'n' } }
        Invoke-ApimKeyRotationMain -UserTargeted -OutputRoot (Join-Path $script:folder 'reports') -WhatIf | Should -Be 0
        $script:posts.Count | Should -Be 0
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like 'Rotate both keys*' }
        Should -Invoke Add-RotationLogRow -Times 2 -Exactly -ParameterFilter { $Row.EventType -eq 'action' -and $Row.Result -eq 'simulated' }
    }
}
