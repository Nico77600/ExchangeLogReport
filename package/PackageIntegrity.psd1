@{
    SchemaVersion = 1
    Algorithm = 'SHA256'
    SignerThumbprint = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'
    Version = '3.3.2'
    Files = @(
        @{ Path = 'CHANGELOG.md'; Sha256 = '83EAEBC54A11FF8B7A6C0F9E1A37B2CF73EF2C13AB8C1B2F6C9BECD313E1E52F' }
        @{ Path = 'Database-Storage.cmd'; Sha256 = 'F7F29B9185FB1FC0852B2369F17617BB3BE2BAFCD6482061F63FD984C8C49A6C' }
        @{ Path = 'Database-Storage.ps1'; Sha256 = '527D926DBDFC5707976F63442B807E28C587EBBAEC1E637E0B6141724236596C' }
        @{ Path = 'docs\ExchangeLogReport-Guide.html'; Sha256 = '03BD176F6DD34DD9449E4505A62ACC0C2DD376771FA8E982908ECC9FC9290BA5' }
        @{ Path = 'docs\ExchangeLogReport-UserGuide.html'; Sha256 = '4D556FEECB4856233A7F3EC1D883F7FA344BF605F37B11AB74CA47F4E6920166' }
        @{ Path = 'engine\ExchangeLogReport.Engine.dll'; Sha256 = '1D70BECA4E399F6D56B8A24F71847012841F3241E4DF1DFDB9CC376031A7DA44' }
        @{ Path = 'engine\ExchangeLogReport.Engine.json'; Sha256 = 'FE328F896A73D0208970E69D94D537B7315C9AA17E3AEF9343EACF94CE7FBC00' }
        @{ Path = 'ExchangeLogReport.psd1'; Sha256 = '399C0DE88EEC6D337144D4B177FFF523D9CC73473A1716427B8B3CE9F0071CA3' }
        @{ Path = 'ExchangeLogReport.psm1'; Sha256 = 'DFDE0DD4579CCCF4303642D8B0CE343F2E7764D3B0B94F5B2A33B19777BF9B39' }
        @{ Path = 'Invoke-ExchangeLogReport.ps1'; Sha256 = 'C1B6D69C1267D18118A9FE77E26495FF8A5741F350F6FB32EBAB9BAB8EF21783' }
        @{ Path = 'lib\sqlite\Microsoft.Data.Sqlite.dll'; Sha256 = '18CD89ACAF99E13A66CC73423CE3CF941769F6E71360F761CE2B8EF552B47C6D' }
        @{ Path = 'lib\sqlite\runtimes\win-arm64\e_sqlite3.dll'; Sha256 = '18D9D96C426B9C4A02636FE3B60798BA8CBED8E39E907AA63EEC3D55BE311907' }
        @{ Path = 'lib\sqlite\runtimes\win-x64\e_sqlite3.dll'; Sha256 = '5B003F2BDA18EDBF84CEC3C0A8DEB2A1B3B7BD1A045937C77F6E698C8B705BB4' }
        @{ Path = 'lib\sqlite\SQLitePCLRaw.batteries_v2.dll'; Sha256 = '1EE3C6FF4D39171690D6FF6F84B4D876ED038CA28E39BB6E74995F52D2AACF8B' }
        @{ Path = 'lib\sqlite\SQLitePCLRaw.core.dll'; Sha256 = '4EB1F407F1A8EF795853C95AF73EDFB9AA7777E8C11AAFE04612691337CCEA08' }
        @{ Path = 'lib\sqlite\SQLitePCLRaw.provider.e_sqlite3.dll'; Sha256 = '7CD7EF412249B59DD8A8483DDD5E1C33C5C5CF91E9A3937D986E8387BE20415B' }
        @{ Path = 'LICENSE'; Sha256 = '58454E0F809A2CCB776B41855D27BA7581AE1AC1289F499341205FF4B829C3F6' }
        @{ Path = 'product.json'; Sha256 = '9BE282D7A90D9741C97B5C4A734EAFCDED15946AE59DE729C4E140AE55D0BD7E' }
        @{ Path = 'README.md'; Sha256 = '233D90D7B1806E063E3C4B98A47CC5E9931A6CB0278BC551B73024A3E613BD5A' }
        @{ Path = 'Run-Collector.cmd'; Sha256 = 'BB100119FF49AB3E452CEC257F1E31DD917B270CE2C1CBBC2EC542A174ABDC4D' }
        @{ Path = 'SECURITY.md'; Sha256 = '752D9629807F89223F718F4C81C8566C9928D427080A10A788BFDC1D0ECCA1C5' }
        @{ Path = 'sqlite-tools\NOTICE.txt'; Sha256 = 'F2285B03FD45469D33664F2C3BB7E18695F1C9C484133DA83243D5413C63AE8F' }
        @{ Path = 'src\Engine.Anonymise.cs'; Sha256 = '2EEB38DFFA69256062223D4E39F26092D7014F5941F676B86A2EA4A532596BDB' }
        @{ Path = 'src\Engine.Chronology.cs'; Sha256 = 'F336CC298463BEAE183FE9AE4B7582A8449A8C2549F08B57CEDA32C0604013B9' }
        @{ Path = 'src\Engine.CollectAuth.cs'; Sha256 = '9372B7BFBE19D0F2199690644477A1D4DA20363924C263CB59B1F1419751150C' }
        @{ Path = 'src\Engine.CollectCounters.cs'; Sha256 = '0C4BCD76EC6E254734B3B6690FC4491F7E10AED41B7AAF7D73BAC549E0A9B8A5' }
        @{ Path = 'src\Engine.CollectEws.cs'; Sha256 = '9FD540FE223407438BC917986C020477C8FF002ADF20F978FEB7AAA48C9E3CA6' }
        @{ Path = 'src\Engine.Collector.cs'; Sha256 = '02B3C26F7A6E4D9131ADB0DCB728E8561DFECCAC69E38AE52BC4939E6BFD0875' }
        @{ Path = 'src\Engine.CollectPerfLog.cs'; Sha256 = '7C5643E4A5F0F56CC819ADBDA9ED21ACA994F532C256517202997B9A67C090BE' }
        @{ Path = 'src\Engine.CollectSizes.cs'; Sha256 = '14246502B58C6F0A6BD8AE81FF443E840FE8B09ED3D4A90B264F092EEE1597E2' }
        @{ Path = 'src\Engine.CollectSmtpStats.cs'; Sha256 = '220E0D3D1CC801DDA4F4AAB6D13685742CBD1C85704F3963EEBBF1D3FAA84649' }
        @{ Path = 'src\Engine.CollectTransport.cs'; Sha256 = 'A9B40C73B6B7D9E2B36EBFF6037C526BCB4E785E3BEB84C90C42249A7742E481' }
        @{ Path = 'src\Engine.CounterCatalogue.cs'; Sha256 = '2839A0680C53997174AFE2C9259AD9B92610C05EE293828A53AA847DB7255E42' }
        @{ Path = 'src\Engine.CounterSet.cs'; Sha256 = '4264B9291D38EA38ABAFFA96EF73E03CEFD8F9D7CBF4A1C7AA7B198913E1D032' }
        @{ Path = 'src\Engine.Device.cs'; Sha256 = '9073E54E10F96CB814710E31DFBF27E71D3CD1A46F11296C364A751708889663' }
        @{ Path = 'src\Engine.Directory.cs'; Sha256 = 'D08D81329BBC7122EE10DF6932DADEA926EB28D5BCFB80F287816E4196A1409A' }
        @{ Path = 'src\Engine.Identity.cs'; Sha256 = '1F65DFCAD68A81F8E52795BB6B18C90D1DE4A75792B2F13154CB5AEBDDD276C6' }
        @{ Path = 'src\Engine.Integrity.cs'; Sha256 = '5661AB777F2D2DB7209949DB8455E29FF139947760E77C06736CA96783309076' }
        @{ Path = 'src\Engine.Mail.cs'; Sha256 = '7D0B762F8D3A0C046BA9D16205041A1146A340AAF83C81133D63D09E3CFA0860' }
        @{ Path = 'src\Engine.MailStatHour.cs'; Sha256 = '011DD23C2AAB91D650185E6E5E76D6316F7AE76D07EF9BA3A4FBDA6AC2E4A83E' }
        @{ Path = 'src\Engine.Pipeline.cs'; Sha256 = '8689BDA2EB4DC0B5B4BEDD240ACFFE712B421C21D3FE6D2C74962F5E8A526D53' }
        @{ Path = 'src\Engine.Prepared.cs'; Sha256 = '2E381F28AE98C5AA6AA0FD297C614D2C97009C025E43DAEE4043EDC42204549F' }
        @{ Path = 'src\Engine.Protection.cs'; Sha256 = 'AE5B260F76DBA60FEFC9CEC7A726A8F9FBF9F3FDA78D56DBA4B093376E53E248' }
        @{ Path = 'src\Engine.QueueMetrics.cs'; Sha256 = '7020AB16F91C4151C15624970800F92FE07F1481112344F2F67027317EEFAC99' }
        @{ Path = 'src\Engine.Report.cs'; Sha256 = '4DE3C6CBCBC1E77EEBDF85FE2CEB0A441484E1EA2349D6FF616E1E90808CC87C' }
        @{ Path = 'src\Engine.ReportDevices.cs'; Sha256 = 'A465130A3F54997ADB244B4FCA55E7A8077240A75D4FF4FE4776705FF2241561' }
        @{ Path = 'src\Engine.ReportExecution.cs'; Sha256 = '0FDF243B73023125FE857ACC2FEA61302DF3E56B1E46EDC20041AEDEFB923887' }
        @{ Path = 'src\Engine.ReportHealth.cs'; Sha256 = 'E7F59436E850C5FF87B28540914DFDEEA5B9B55F6780CEB76C0366F2E295D55E' }
        @{ Path = 'src\Engine.ReportHtml.cs'; Sha256 = 'D5D11A71C89D1C0143E8C9E742CF1A4C98311CF78CF35BEC067EF5CA2CDD4A8D' }
        @{ Path = 'src\Engine.ReportMailStatistics.cs'; Sha256 = 'BF48C564700C80D5AE67EFAFC93427F84826FA9ADE778300791DE2F608C40CCB' }
        @{ Path = 'src\Engine.ReportOnboarding.cs'; Sha256 = '3A9460122FAD1A440C5962784703EE5D2B90393698CBD2F99B47AD0BD28EA99A' }
        @{ Path = 'src\Engine.ReportQueues.cs'; Sha256 = '6C10096BF6361D1F6CDE3F28CE712A541E4ECFF819C02C14723105A363288E96' }
        @{ Path = 'src\Engine.ReportRoute.cs'; Sha256 = 'EC452D63C828DF74966F1D485BB3FD0A2E1374300220C0D5C58D88EDA3DE9602' }
        @{ Path = 'src\Engine.ReportRows.cs'; Sha256 = 'B0A31DFE871E4D05085C5FA2628C76C271A9843944FCD82DF150EDF14DE19753' }
        @{ Path = 'src\Engine.ReportSessions.cs'; Sha256 = '83402D88BC0DBADDC6494CFC63372ECFCF0802076220246DD1BBE7C51467D856' }
        @{ Path = 'src\Engine.ReportTranscripts.cs'; Sha256 = '95F0501F90CF566424B508A02C7C10A5D7B330C702E843B7E2F3EDABEF1AF803' }
        @{ Path = 'src\Engine.ResultModel.cs'; Sha256 = 'BF3CFF06CF1A117E5A249C6B8405F61FC9AD4EA478D119C052C2B4AA36301BA5' }
        @{ Path = 'src\Engine.Schema14.cs'; Sha256 = '0AF7A86C07076A2DB83BE0D8F330E7EB786B34E1D802E3124AAC9B21BDB1CA13' }
        @{ Path = 'src\Engine.Schema15.cs'; Sha256 = '47578734F2479176B04ED5E29A6EEBEF4A2CD49A71D79C195ECEBA5D5606FC8E' }
        @{ Path = 'src\Engine.Serve.cs'; Sha256 = '07009196781979FBCF6F2078DBDFC8FCADF44E8581569DEC6069B3C8A49E4E73' }
        @{ Path = 'src\Engine.ServeAggregates.cs'; Sha256 = '8F12C656D877E475C862F82744DABD6326703755BFFF0D5CC2B5A846334270B3' }
        @{ Path = 'src\Engine.ServeBrowser.cs'; Sha256 = '865D70E479200699F7B422D2D9909AAA373A7566E08E90D3632749352C038EF5' }
        @{ Path = 'src\Engine.ServeDevices.cs'; Sha256 = '5ECA2BD8C6D77BDE35E3DDFCD8DD8294C6552835AC226E99B8186CA45BB6E022' }
        @{ Path = 'src\Engine.ServeDiagnostics.cs'; Sha256 = '8987091D9C4340EAB67D1CE56D5067262787B385C92677FECBA3DBFA29C538BA' }
        @{ Path = 'src\Engine.ServeFilterExpression.cs'; Sha256 = '395BAB827CF6434B0C03A538AFA98063FCE9E8A10A4A30C79469EA2D9074D0BF' }
        @{ Path = 'src\Engine.ServeQuery.cs'; Sha256 = '36ADC437D7B5D1BEDBAB585D7EA58F3CEC7A241C1DF31DAC57C95F42FD253480' }
        @{ Path = 'src\Engine.ServeQueues.cs'; Sha256 = '7C7D15664CD429688316F23219B7B250744E5C134EF9CE0346B373811C3A05D4' }
        @{ Path = 'src\Engine.ServeRollup.cs'; Sha256 = '8E4E0E389349E725C781E6AF45A6E0ACC52FF69C05E00CCD779C32BF36AFBFD0' }
        @{ Path = 'src\Engine.ServeScan.cs'; Sha256 = 'EA2CD55CC0907F2262017B141B633709EBA7FF576B62D6F19DBD157EA9D67A1A' }
        @{ Path = 'src\Engine.ServeStatistics.cs'; Sha256 = '33AE830C5D24FC12EA7C0BFFB26959982CA7A9A734DDD17B80681A93848E80F3' }
        @{ Path = 'src\Engine.ServeUsage.cs'; Sha256 = '127138D1B3B0919F0CCDB95FC3F4DB1C09227EF86FF02998007A9C60491ADFB5' }
        @{ Path = 'src\Engine.ServeVerification.cs'; Sha256 = '6D50DE86B283C8D513485DA654EDC54C1709FDCDFFE76ADA197589A4DC6DF087' }
        @{ Path = 'src\Engine.Sessions.cs'; Sha256 = '9B61193B40F192EBC2BDC4E931055D7F5682995F2029153469295C86DFFD6C28' }
        @{ Path = 'src\Engine.SmtpAuth.cs'; Sha256 = '6DC2C202600C7E6A44E99941200E37F06E9D03D0E1FBDDF653AA6BF0549336E8' }
        @{ Path = 'src\Engine.SmtpClients.cs'; Sha256 = '24FDFAD03996C0AF714C64ACC73CA29C320824A0BE2B644477571006487B93FA' }
        @{ Path = 'src\Engine.Store.cs'; Sha256 = '17B257CAB9E43F679DB30C5D90DEA030DBD81ABC6543371A66D29E08476DF1E3' }
        @{ Path = 'src\Engine.Text.cs'; Sha256 = '1D77D874448A931CCBCD367CEAF1EBC1C35FCAC78EA00D2BC545DD064F3AB4F3' }
        @{ Path = 'src\Engine.ViewClientAccess.cs'; Sha256 = '5B5D15D31C0F0A7A35D95EF6E50B2F0E3F934F27F92AD5CC74B95F0956963EBD' }
        @{ Path = 'src\Engine.ViewDecommission.cs'; Sha256 = '04D7B7CCE2A5033AEF6A873A341401325FCE9D00A3E895352F2AF826462CFDCD' }
        @{ Path = 'src\Engine.ViewHealth.cs'; Sha256 = 'F061D95C3589D5BD571B5583FDC311E5523294B12FFC27D17D6A0F728ABD51A8' }
        @{ Path = 'src\Engine.ViewMailFlow.cs'; Sha256 = 'E6F34D1BC4C6E620912356F66B078A3EDCF47140FFAA5AF6C91C5430FB94C2C4' }
        @{ Path = 'src\Engine.ViewSummary.cs'; Sha256 = '8EDE0C235CB02B2016E70591173A816ABAEECCF627E4F22007F7C50DDD9C9704' }
        @{ Path = 'src\Engine.ViewUsage.cs'; Sha256 = '50E7842FF60A7E1F2847F7BDA26C87D30A4E02911DCBC55E26C1A54C989916E9' }
        @{ Path = 'src\Engine.Vocabulary.cs'; Sha256 = '7C675690297297C27E89445F037FD0C8FD82F3658358A12C8AC12D330DEE06A3' }
        @{ Path = 'src\Engine.ZoneMapper.cs'; Sha256 = 'DAFA7D81F5E15C1AA9A1A17463E0C75ED6E93C9968321245BB50499C56EB013D' }
        @{ Path = 'src\Get-ExlExchangeSettings.ps1'; Sha256 = '06EFCF3FC8790A97666BFD50B0B2998D548B37E4D53C0484997AC5F861B982FD' }
        @{ Path = 'src\Setup.Config.ps1'; Sha256 = '1536816533AAD18DBBFB2172E3BCD6ECE9ACEED831CFAB125AA561A78BFFFC58' }
        @{ Path = 'src\Setup.Gui.ps1'; Sha256 = 'D8ABBD719D04D905688DAAAAC517FA611759475186F0C351D1902313B394D96C' }
        @{ Path = 'src\Setup.Model.ps1'; Sha256 = '2E8D0B4FA7763A779FCFF6A02620F1A3F2B5CC79C6123CAF9EB87021765B7DF2' }
        @{ Path = 'src\Storage.Audit.cs'; Sha256 = '26B07002D430C5CA909ACC4471F7ADF2691136DCFF564FD3A3AC068B170B2181' }
        @{ Path = 'src\Storage.Cli.cs'; Sha256 = 'DCEBCB8B58829BDDB82BE25B9B7A5B93009FE65CC1E8C78762577162CCE039C8' }
        @{ Path = 'src\Storage.Fingerprint.cs'; Sha256 = '6D5E647BAC54F83A07DFEB3D3BFF41B77842B72442CBAA7A7B05704F0B4F7BB1' }
        @{ Path = 'src\Storage.Integrity.cs'; Sha256 = '610EC9A8E7EB128EE1B7DAAE8966C2B62DE3CC7A2FCE099BC73806F70EE2A1C1' }
        @{ Path = 'src\Storage.LegacyRollup.cs'; Sha256 = '29FA84CC7C732F22A889BBB23A0CB3780702958BDC8C2AB455C87D0A019C4F56' }
        @{ Path = 'src\Storage.Maintenance.cs'; Sha256 = 'D45471EF1EFE66D12A5151AEE09BB1A072C851D2F2139A7EC6990E89A2E7387E' }
        @{ Path = 'src\Storage.RollupVerification.cs'; Sha256 = '4B04ABD846C0F424462FACF910FAB8A27B28D78A97139AD5D256A825C2E22388' }
        @{ Path = 'src\Storage.Safety.cs'; Sha256 = '0F72423CC1AFDB4C8AFADE3E1B635DA93BDF05D16D5FF2077D826C6DDB405D2F' }
        @{ Path = 'src\Storage.Schema14Verification.cs'; Sha256 = '68E0F79767FC19D72644BAD997DB6B33977DB5E2C5B114C9E245F95FE990B402' }
        @{ Path = 'src\Test-PackageIntegrity.ps1'; Sha256 = '1C517B8D3254D68A6502882E2831E1354BBB6377C51D4D8A0D311E4AD0404BE5' }
        @{ Path = 'Start-Portal.cmd'; Sha256 = '4037C36B29A73D60B3004C61BEC04A5AA44285F9DA3DEB344CCB03691D1E9D37' }
        @{ Path = 'Start-Setup.cmd'; Sha256 = '6A97360BDD605F5F48971F978373175086E30540B6C164405F3F9C836BD0C40B' }
        @{ Path = 'Start-Setup.ps1'; Sha256 = '4C61C27D65D826A178A083DE7C4425217BD984CAA0FE66E37D0288F761E21537' }
        @{ Path = 'templates\Report.help.json'; Sha256 = 'FB5E35D448B1163B039084213CA923730723CF37FE3264330611EC6799AB13C4' }
        @{ Path = 'templates\Report.module.chronology.js'; Sha256 = '70CB44CF202DF332F7C17A3C0BA2F566038D4CCF6F213F9E81AF3E5D944F22BC' }
        @{ Path = 'templates\Report.module.clientaccess.js'; Sha256 = 'BBF66762D12EF2187F2B9AB1B2EC4867E9FEA03F64594BE86A4C7E1FB31608AA' }
        @{ Path = 'templates\Report.module.decommission.js'; Sha256 = 'EAD4634B28E8747739AFB84970E858F4D49E670353F55ED400BD821E24C708E4' }
        @{ Path = 'templates\Report.module.devices.js'; Sha256 = '2EC934341F8275364FBDE69E127903D8340ED2E9E3F32EB0327CADA7CC5415A8' }
        @{ Path = 'templates\Report.module.health.js'; Sha256 = '0DB31713F9B4402CFF00D519BB831713B12956E7D417C8383F87B3E46C31B37D' }
        @{ Path = 'templates\Report.module.mailflow.js'; Sha256 = 'FFD49EE8212678C42992486C4CC86666B2213FAE1284036B6F60F725EE6D5F43' }
        @{ Path = 'templates\Report.module.mailstats.js'; Sha256 = '96FE676A9A9AE92AA94F7B1B0E8C740AC9A7091BE5B42EC6A573BD762E062D83' }
        @{ Path = 'templates\Report.module.messages.js'; Sha256 = 'A406D222C072516147F0240F94C38A7821A21EE9DCDE021014A38C348F5F987B' }
        @{ Path = 'templates\Report.module.onboarding.js'; Sha256 = '596BD0499E43E6D25531473CAA1978F518810E31FE8F216FE9F56871827514E6' }
        @{ Path = 'templates\Report.module.queues.js'; Sha256 = '3C845B0857899D24224E72A2CA1F1070FE5464140CC5E68AF4EF7C8E26373519' }
        @{ Path = 'templates\Report.module.usage.js'; Sha256 = '0A7CEF70522D2D4EDB974C28E8B749036062A9CE7BAEA3ECB078433F31EC1186' }
        @{ Path = 'templates\Report.module.views.js'; Sha256 = '8782CD103C0DB6E7799240FB8158C6B3BF493A5384FEF6FA003433EFDAA9D2C2' }
        @{ Path = 'templates\Report.reasons.json'; Sha256 = '2A720F4283095C29A20591E3A49EE15AD481A10C801086BA5D357C987DE76C4C' }
        @{ Path = 'templates\Report.template.html'; Sha256 = 'B77AFA2DD3362532518D5E4CA2667C6A47B10BB15BC5443D092C89100F303A41' }
        @{ Path = 'templates\Report.template.js'; Sha256 = 'E04AB9B2F50607195AAC300594FD915FFAA209F16D80BC3AE07895D96555143D' }
        @{ Path = 'templates\Setup.Gui.xaml'; Sha256 = 'AE4B962E798F5F2A114F3F3AE44CE1298456A8BC7F6A1293693F3A2BFE80E2AA' }
        @{ Path = 'THIRD-PARTY-NOTICES.md'; Sha256 = '9FFBB6AA783E62DD3325F8FF851AC63045515B5BED33D09D34CE8915C3A0062A' }
    )
    DistributionFiles = @(
        @{ Path = 'powershell\Accessibility.dll'; Sha256 = '5E4FF7A6B9F42B308A133FB3CC69D6C76126A7C88DA9150831E9CFA4BA7B0347' }
        @{ Path = 'powershell\build.manifest'; Sha256 = '07368749F01394E1FF712194D4732A7691699DA25E17C0EB445688784E605F2E' }
        @{ Path = 'powershell\build.manifest.sig'; Sha256 = '2025D032FBC003EDFBC8B4C39EE57964E9A4BB9CB100346E5CDB8CE224423E5B' }
        @{ Path = 'powershell\clretwrc.dll'; Sha256 = '66B8EAB6C7228391DDF90CDCF357943ED57D8A8C25C8774C73A12AC07F9D9D97' }
        @{ Path = 'powershell\clrgc.dll'; Sha256 = 'E5DC8F037F0A5E38EE8AA8010C48AF214DBB5F6698F60BE3988FA5C304930A05' }
        @{ Path = 'powershell\clrgcexp.dll'; Sha256 = 'B9EFA39B81FB064A8E7CBFD5318272E530A7186A22B3FA0FB9CC9A3BA619DA3D' }
        @{ Path = 'powershell\clrjit.dll'; Sha256 = '490133FF966BAD4E5245A22340A2C4BD0D1732CBD040C67427B97B9BAE8CC31D' }
        @{ Path = 'powershell\coreclr.dll'; Sha256 = 'F0420C9CAC0F66E069539DF07783BEEA3A64A08D15FE064A1754832265601308' }
        @{ Path = 'powershell\createdump.exe'; Sha256 = 'EAB13DAC937AA1F39E4516CF73032F20DF5B8040159A01EC1518E4D96308236A' }
        @{ Path = 'powershell\D3DCompiler_47_cor3.dll'; Sha256 = '84B13B3AB2E871E2240DA919769C5987CEBDA33A0F5ED7BCAA5F413CBEEC6418' }
        @{ Path = 'powershell\DirectWriteForwarder.dll'; Sha256 = '8A965746D0F7A5EC5D0ABADB8F5E89644881103AF3D5C915155869C77B240240' }
        @{ Path = 'powershell\en-US\default.help.txt'; Sha256 = '5AD33AD117ECD78AD5E84AD745E69D45E6A6A10E68A0C7333C2CE95E102FD602' }
        @{ Path = 'powershell\getfilesiginforedist.dll'; Sha256 = '153EEFB2EAFA8B2B909854CC1F941350EFB1170E179A299DE8836B8EC5CE6A7A' }
        @{ Path = 'powershell\getfilesiginforedistwrapper.dll'; Sha256 = 'E902E138C6B49385B5829EC07FA81BCC48A341FCFAE428E159247D3F803A21B4' }
        @{ Path = 'powershell\hostfxr.dll'; Sha256 = '0FFEA6028870990E6E4448C8C56F93044FFD51467B8DF137F0BA6C5BD0905510' }
        @{ Path = 'powershell\hostpolicy.dll'; Sha256 = '63C898DAF83FCF5674A26CC5DE9FFFE2AFC0CAAEABE5C05CF92DA2FEA18C6C37' }
        @{ Path = 'powershell\Humanizer.dll'; Sha256 = 'CBF28514A3112E0366D5F8E876E5A2D0333A23DFA0EEF860EEA4825AA8D8D6D3' }
        @{ Path = 'powershell\ijwhost.dll'; Sha256 = '45224CE6BA66B16B7271B9DB6F943CD1076F4E765955E5019CF4F87D736DE1B2' }
        @{ Path = 'powershell\Install-PowerShellRemoting.ps1'; Sha256 = '259DC7F1A28C5BE46CDAA5B2C198502ED5D069FAA384E253311A05E308E06D1C' }
        @{ Path = 'powershell\InstallPSCorePolicyDefinitions.ps1'; Sha256 = '27336D9167DFC721F00E4EEAD26DAB80A95DC29F2FA1F63AC13F0DE6A66869B4' }
        @{ Path = 'powershell\Json.More.dll'; Sha256 = '1AA495CA9FF6FA885C9CC1B9C002E5160A029A73B3827CCC0A7210AE202F6F71' }
        @{ Path = 'powershell\JsonPointer.Net.dll'; Sha256 = '0A4ED59EDAB18590B8ABE72FA276284B9DDCAB553FAB7CDCBEA88A0660165A26' }
        @{ Path = 'powershell\JsonSchema.Net.dll'; Sha256 = '5185B977F58A6707E1555AA142181489A9E6D753F10528456F6B38B25E835226' }
        @{ Path = 'powershell\LICENSE.txt'; Sha256 = '296604F12546653ED97726DC5FC2F3945D4CCA1F07ABD2589F531647177B06FC' }
        @{ Path = 'powershell\Markdig.Signed.dll'; Sha256 = '3526932D391B44C2DAE3AE2820ED8D2D91E18A7A6F11C38892588D7773F7C997' }
        @{ Path = 'powershell\Microsoft.ApplicationInsights.dll'; Sha256 = 'C274892B93748C3D11EE5D98F6E183CCB5BB77FF7473CC82895261C04D1D0C1F' }
        @{ Path = 'powershell\Microsoft.Bcl.AsyncInterfaces.dll'; Sha256 = '2F4395977BC77A1F172424CA0542BF98FBFBA264FE167205721E5484875C6098' }
        @{ Path = 'powershell\Microsoft.CodeAnalysis.CSharp.dll'; Sha256 = '22ADCE9EAF91778ABC1F736E3544F436E60A72AA5ECC756DC46B7325213EEC98' }
        @{ Path = 'powershell\Microsoft.CodeAnalysis.dll'; Sha256 = '68C4794C8B4552CED96F56687FDA007A5FF75AF3D11AE56533697AD2016EEECD' }
        @{ Path = 'powershell\Microsoft.CSharp.dll'; Sha256 = '808D63E5D1444C0D516BEE80A517F7D2575722F69542E0C363012AEC6FD3205E' }
        @{ Path = 'powershell\Microsoft.Extensions.Caching.Abstractions.dll'; Sha256 = 'F8BFC7FF0ED26212F9FA2E36CD33A9CAF80E5AA47C04A3E8E50CA48AFC1922C3' }
        @{ Path = 'powershell\Microsoft.Extensions.Configuration.Abstractions.dll'; Sha256 = '6EE4AC2743C791AF05E20A587BA95A189071CA34E10EDCFA361ADC8D0FDE9011' }
        @{ Path = 'powershell\Microsoft.Extensions.DependencyInjection.Abstractions.dll'; Sha256 = '310FF4462190CCB33CA23EF21BB28BDF6B7C99B37A5B87F3EBA49DCB400CCF5D' }
        @{ Path = 'powershell\Microsoft.Extensions.Diagnostics.Abstractions.dll'; Sha256 = '80B86637B39F85460931D8EDEFF5348203CEAA6391B17EB3AE7AD049402483CA' }
        @{ Path = 'powershell\Microsoft.Extensions.FileProviders.Abstractions.dll'; Sha256 = '62FFCBC5B6B57E39D1C35CBCCE2656C1F89D60007AB9590F35FD809C3B49B6FC' }
        @{ Path = 'powershell\Microsoft.Extensions.Hosting.Abstractions.dll'; Sha256 = 'A4D54437198C21F91FB74DB2A63821045FFB4CE7A3966420210C8D33EDCF6E2E' }
        @{ Path = 'powershell\Microsoft.Extensions.Logging.Abstractions.dll'; Sha256 = 'C80B43B4A2263751301FA1B0432FDEE03E6EA714279AAB250D4A7CBA5C0F724B' }
        @{ Path = 'powershell\Microsoft.Extensions.ObjectPool.dll'; Sha256 = '3F3DA8A92203FDE559C17C3D0DCAFE568DE5C5C75E3572B45D2066B4B22D9DAE' }
        @{ Path = 'powershell\Microsoft.Extensions.Options.dll'; Sha256 = 'AEB12F04CB4914F01137F029BB4F78F0EB88BB71FC6A021F5BD4B4ED4FDC4BD5' }
        @{ Path = 'powershell\Microsoft.Extensions.Primitives.dll'; Sha256 = '55B73EF539C8C3FA068C2B811E7F571D52887EE74EBC946CA99CCF594A3659A9' }
        @{ Path = 'powershell\Microsoft.Management.Infrastructure.CimCmdlets.dll'; Sha256 = '2D30E93FC179850A5B71EBBDAB6ECF30115E1B3433FBA35530078E3D7F0D8CFD' }
        @{ Path = 'powershell\microsoft.management.infrastructure.dll'; Sha256 = '4BA2090C2C476C5837C70C0FD0EBE91487DF7AA7997383023EC7B496EC855737' }
        @{ Path = 'powershell\microsoft.management.infrastructure.native.dll'; Sha256 = '426A033BF7D4F22F0C5853A1EA4799F3686BE32CF945F0F7ECC5CD51ACD27558' }
        @{ Path = 'powershell\microsoft.management.infrastructure.native.unmanaged.dll'; Sha256 = '9BEE4E35576355156F00E2E47EF57AA2C8CA64390C112F083A772F2219026293' }
        @{ Path = 'powershell\Microsoft.PowerShell.Commands.Diagnostics.dll'; Sha256 = 'AA61D0D2ECA28D8231C97FE6811F9B0BF75BA9E7829808E4C31162386EBB1368' }
        @{ Path = 'powershell\Microsoft.PowerShell.Commands.Management.dll'; Sha256 = 'DFE3F0ECE5511DA088CE62F6AB27DC22A3B1229217279857F77607C16C70F98D' }
        @{ Path = 'powershell\Microsoft.PowerShell.Commands.Utility.dll'; Sha256 = '36D7B42EFA286E867591DABB5DA52C628D1F84CBB09BE4AC8519D06FCAC19B0D' }
        @{ Path = 'powershell\Microsoft.PowerShell.ConsoleHost.dll'; Sha256 = '24A86C685ABEF375A685165D3B57906A9AA8E46F28F32430AD2D30DBF7CBFE8E' }
        @{ Path = 'powershell\Microsoft.PowerShell.CoreCLR.Eventing.dll'; Sha256 = '721CB953E81326F56D092AA91F093612023FFC8D003E60C80A7F46714B70F61F' }
        @{ Path = 'powershell\Microsoft.PowerShell.GraphicalHost.dll'; Sha256 = '969D4B3EB4FCC595E6E25D06F440FCD172D58793DF168B780DA6A8C2BCF28DE3' }
        @{ Path = 'powershell\Microsoft.PowerShell.GraphicalHost.dll.config'; Sha256 = '04EF1B37822130AE6AC35D2CA9CB5224C87FBEB3AD2B0C48F953C87B083CC26C' }
        @{ Path = 'powershell\Microsoft.PowerShell.MarkdownRender.dll'; Sha256 = '2C9721468E60041D6D7B6E6DF05AF2E8B6395647245DE917878A93C6243E7605' }
        @{ Path = 'powershell\Microsoft.PowerShell.SDK.dll'; Sha256 = '08FE20E89BAB286D441A25E4CB0E1EB6C9489FE704A500A9AC44B771FAEF9609' }
        @{ Path = 'powershell\Microsoft.PowerShell.Security.dll'; Sha256 = '947D66D032998231C838A8540FA2EE3AE3C111C2340EF358AA069DD48F0195A1' }
        @{ Path = 'powershell\Microsoft.VisualBasic.Core.dll'; Sha256 = 'B4B649B1A168EEC47AB9B328F52E5AE397F7FAA0AE46F7B87E6A89E049952B8A' }
        @{ Path = 'powershell\Microsoft.VisualBasic.dll'; Sha256 = '443DDAC6707AA7C78E08C65B2CC3E6CC9AA16F67874D0BCB7BE4F953CE88B005' }
        @{ Path = 'powershell\Microsoft.VisualBasic.Forms.dll'; Sha256 = '81449C7A619EB0928AEF47F07F4F046AE749A96D8C23D59D911848A43D9594BF' }
        @{ Path = 'powershell\Microsoft.Win32.Primitives.dll'; Sha256 = '4420FF70C6803518D8514415552499FD140B96FF469F424AE10664CBCEE7B049' }
        @{ Path = 'powershell\Microsoft.Win32.Registry.AccessControl.dll'; Sha256 = 'EB2C559778ABBE40928E5A6B7EABD80C025A20CC1334AC7500DA88A81AD3A21D' }
        @{ Path = 'powershell\Microsoft.Win32.Registry.dll'; Sha256 = 'E26EF1F95460E90D052B428641C963D1686BAB9398862D3228314B03056D014F' }
        @{ Path = 'powershell\Microsoft.Win32.SystemEvents.dll'; Sha256 = '564F5683C1E99B3A48C60CC4E1C6ABA0ECD58D9DAD8ED568855C395A0069215A' }
        @{ Path = 'powershell\Microsoft.WSMan.Management.dll'; Sha256 = '18C9110994FE69A7796AE728C9B77C400929A25027929BD0227FD6B05A4AF275' }
        @{ Path = 'powershell\Microsoft.WSMan.Runtime.dll'; Sha256 = '315CB2C9AC99656B7A68DB30195D76010816BAA31A573121867EC813C2EFC8B0' }
        @{ Path = 'powershell\Modules\CimCmdlets\CimCmdlets.psd1'; Sha256 = '485C6B145320C0F14EB90C63EE651AA48F736BDF3F56124486931F6F0D5E687F' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\.signature.p7s'; Sha256 = '6B9BF284F1E52DE1C8E5848B8C6BBDC9C5C32F670230C87F872E813B7C94E145' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\en-US\ArchiveResources.psd1'; Sha256 = 'E5EC59E038024DA598C0F2A8E596F6F8B365A80194F54221F97097C994E45BEA' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\Microsoft.PowerShell.Archive.psd1'; Sha256 = '5E58C210A5D14ADFC87F165794F8CE57B22E6A10CC7D681A211A6AAA28F5A348' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\Microsoft.PowerShell.Archive.psm1'; Sha256 = 'E758A81F5274EF6C249D537623F5AC57348CC4725E9D6EA48E6792C557FE8870' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\Diagnostics.format.ps1xml'; Sha256 = '9AB6A86CBF390BD434B5F0BFF393D6A5BD2848B787595B46C1B5824D6CC1A322' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\Event.format.ps1xml'; Sha256 = 'E2BB5ED3A34C51D847297A83A66F4F6743F4003AD365C054FFD43897BB6B0988' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\GetEvent.types.ps1xml'; Sha256 = '9C0E11E0C9A0B12E902A933AAF4F501B1D7A977C06F25354903B94655B23DB36' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\Microsoft.PowerShell.Diagnostics.psd1'; Sha256 = '2DE7761127C0B6BE7847FB4B6D0AADA06FD4AB03E7C1DFEE92829A5FEF56FDEF' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Host\Microsoft.PowerShell.Host.psd1'; Sha256 = '954A1A6ECDE16F76A0257B2BFF2F973DE1B2407EFCD1112AA39552A3D34FB7A3' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Management\Microsoft.PowerShell.Management.psd1'; Sha256 = '678ABE35E93358C1E16A13A7255D596BC3B884944C6BCC048C4C8E02A0829B7C' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\.signature.p7s'; Sha256 = '37138CC59F8848FE54B9743786F00E89C3D5CAD38D8AFAE30E427894A3B6EDD7' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Azure.Core.dll'; Sha256 = 'FC1745121E65BD1ED894D1435BEEBB8FA031B07553A4903A5269D05F321EFAF6' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Azure.Identity.dll'; Sha256 = 'C3F6E89025571DB05CD6E66F5C4B4B48CE18E58EEC6B8593242DC96C62534D78' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Bcl.AsyncInterfaces.dll'; Sha256 = 'DB2145FFF80FEAE168AC078B2052B0BEB165899CB648394B708C5ADBCC94FEA5' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Bcl.Cryptography.dll'; Sha256 = '4A6EB533D741DDA8820E8254914903B22F1B6CDD1D07DDBCE902BA18E8D71125' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.Configuration.Abstractions.dll'; Sha256 = '748FD0170ACC4C4ACEA13764D665F4D64FEDDCA6F7CE3E384342A60D19AF57F2' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.DependencyInjection.Abstractions.dll'; Sha256 = '652E995F27C09ED7620CD3D48AE55D10B62A3BD786236640962891A423362828' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.Diagnostics.Abstractions.dll'; Sha256 = '280486C7AACB4D5DDF6A0992A9623635B8C0B065B3359FD05CA43A06278FA5EC' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.FileProviders.Abstractions.dll'; Sha256 = '5DDF3F2B5E85B118CF86011E9332E7333668313C01A6CAE08C1DA448172D327E' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.FileSystemGlobbing.dll'; Sha256 = 'F898BD5EE0D9456F9099035957BE01ADC5984A2B3832238DEF8E3FF421D63222' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.Hosting.Abstractions.dll'; Sha256 = '65D382F945802ECC8478084D46DF7606B4DF5535A10030AF1E2D6D43AAF60B24' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.Logging.Abstractions.dll'; Sha256 = '56B7C6BA55280E212CF3D68C0F73CB5B9DD8F449C56AC1C83DAAB13CA072BB42' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.Options.dll'; Sha256 = '0312FF868F0098069195E0D589EF77E187C180BF40D92DDA4B279FFC4690292D' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Extensions.Primitives.dll'; Sha256 = '1E4DE5AE74B066807AC7CE1A046A090BDDA75FED0A8CDD8F60E3FD6E4E6402DA' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Identity.Client.dll'; Sha256 = '63B8778B36BE4A54BE3054E8D1248ECDF14FF7CE08D4C4BF35A04BECCE3E2F7C' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.Identity.Client.Extensions.Msal.dll'; Sha256 = '01A99F171106711DBACE27458915D0E6037D3D471C8E67242866AC0425234119' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Microsoft.IdentityModel.Abstractions.dll'; Sha256 = '66A01F2435572256D6C8C2285205F9C58214EE357A17C9146C64C5049B514362' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Newtonsoft.Json.dll'; Sha256 = '14BDE59948626A156BC4815356C406B8C18EFD71016F080963B8F01422062BE0' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Commands.dll'; Sha256 = 'EC8A5B6CB0D0D08CF521FD67417130E7DE1D0D834E7D33E47389E6A11553CC7A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Common.dll'; Sha256 = 'E2B14A1423240610F621BCBCF939F49F4F074C5BDCB05906CD840490E110DBE4' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Configuration.dll'; Sha256 = 'C52E131E111672BD37AB56C257DC3C8990F946380C78CECF59C3B0A9407DE0D8' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Credentials.dll'; Sha256 = 'B42689AC4926B3FDFCE0A2129B35761EA1445D2AE46E5E6A8A9E91639A1557F5' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.DependencyResolver.Core.dll'; Sha256 = 'CE1DBE2DB5559A0372E1B3DFD6C5EF84C0A89C232CBC89B6DD986D708BD8D311' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Frameworks.dll'; Sha256 = '0C4A08A4F792FEECB69D4DD70F1357A0899B9B545D57CB1B6CF9CE4555573701' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.LibraryModel.dll'; Sha256 = '9680D891F3B950F8294B61BF7C7ED384DEE626530C968ED0E58E2FF1A4209FD5' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Packaging.dll'; Sha256 = 'AAB4A39A3F9B883A381637262B5FD57E8D2A2DD1B2DA5F2167E1D849B65D4B59' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.ProjectModel.dll'; Sha256 = '7C5315DF0E491D9FC92CFE5A093EB0E9D78F4C2FA11FE578485AF252056B5F4A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Protocol.dll'; Sha256 = '4E0CE57817C43CEC95268F6555A335980A708808A030C8265DB413BD580A94D1' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\NuGet.Versioning.dll'; Sha256 = '1B9C57ED6D14B7A251E56C7CA131E61D50407C3CEFA495B016984CF24C1C347B' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Buffers.dll'; Sha256 = '2D78D770C9CB997199154AE8C018B9F1D1EFBC86729F7264DDE6DBAD2A12CAC3' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.ClientModel.dll'; Sha256 = '5B28B2484A4DF6B26E0217535580B6CB0E05248542C53DE48C0B3039A393FAFA' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Collections.Immutable.dll'; Sha256 = '03C35DF940428ECF44E2E7F3E74A0494032D483A87AAE13C9F53D65CEF0C9994' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Diagnostics.DiagnosticSource.dll'; Sha256 = '13CA81EF43A562D30985230811FA1A2904BFD16385FC2714E6FA79FD93F4B93F' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Formats.Asn1.dll'; Sha256 = 'FF46923107916D1063F5D4AA16417ED379826E5652D1ABC59DA7D9DD8A0611EE' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.IO.FileSystem.AccessControl.dll'; Sha256 = 'E6026501AD4056FF2F1655B0AFDFE8923BC6E8FBAD67E1E9EF56E3002F49FBB9' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.IO.Pipelines.dll'; Sha256 = '7B4F55A2AC3615EFD3B3A5BB331ABBA30A994512A2DF03A18CE7E39170EDA0DD' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Memory.Data.dll'; Sha256 = '6773596027E32743CEA03276EC8F1A6A362CE50AE0CD550777C0E5399636DC28' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Memory.dll'; Sha256 = 'D5E8E4866F9CFA66F7765660F84B210198893E55335487AFE5EBDA342C0E913D' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Numerics.Vectors.dll'; Sha256 = '556787047F948E72BDA85AEF65B9104D8E61DF39A0DFA2A82F8ADE647925B3C0' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Runtime.CompilerServices.Unsafe.dll'; Sha256 = '08CBD7278B66F1E68425A82D4B97181A4130D93E3DD91831407ABA7212CCDACF' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Security.AccessControl.dll'; Sha256 = '1FDA491EEBDB19EA0A83CF6C16AB5DD004A1BFDFC845EDE017EBE0945BEB927F' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Security.Cryptography.Pkcs.dll'; Sha256 = '92B834ACF24539CD68C6B25940BA3E38598364B3AAA0C69FC6612069061ACAF0' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Security.Cryptography.ProtectedData.dll'; Sha256 = 'A79AD1E9E7205BD790F40D6C1900BAF1A9C8CAA06089878D24ED3599AC3228A9' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Security.Principal.Windows.dll'; Sha256 = 'B4D8E15ADC235D0E858E39B5133E5D00A4BAA8C94F4F39E3B5E791B0F9C0C806' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Text.Encodings.Web.dll'; Sha256 = '552BDA2C304C66966E9EDAF2C57E9A8CDE9E27A6E396D38A9E37A7A1C4EC192F' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Text.Json.dll'; Sha256 = '940B1F27900CFAD29014C12CE4F154A470684636108B27A88A054FC1E7A453B4' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Threading.Tasks.Extensions.dll'; Sha256 = 'AF4E13EF418FD89B432DE20CD1DFB7FA10A7179C8DD049C9856316E50C5949CA' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\InstallPSResourceGetPolicyDefinitions.ps1'; Sha256 = 'B73D806CAFAFA9545C7461D86705AAE8594464D09F6A2AF8D6C8CDD327C4276E' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\LICENSE'; Sha256 = 'BE5723395260D4F07283D596F4B375810EB695653D48D52A5062C0F7070573A3' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\Microsoft.PowerShell.PSResourceGet.dll'; Sha256 = '4C559A92012B81084588429A9BAAC32669490C6153B5F7FCE950C7EA68F1C7D9' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\Microsoft.PowerShell.PSResourceGet.psd1'; Sha256 = 'A1566F38C100A5B482C99C9F26A22A32956B3EDD80B953681B2242333A146022' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\Microsoft.PowerShell.PSResourceGet.psm1'; Sha256 = '3D887E294B5CD8759478441996C086CCC01E35E42AB7930AD9EAACA2A1A320B7' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\Notice.txt'; Sha256 = 'CB3714C1F7FC609FEE9264C5F7E87DF89121D09242A4DCCEFE4815E9D784AA65' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\PSGet.Format.ps1xml'; Sha256 = '1D53C1F0AE748E98B39ACE6CCF8CB27CC388BFC5C9EE5FDFDAC579B205236D73' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\psresourceget.ps1'; Sha256 = '0E5326A09E6E292597D8BB6D3B24FA6127FA9C96C9D86BCEA9227B3C12AD668A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\psresourcelist.dsc.resource.json'; Sha256 = 'C0C22C9240D3B1ACBDE75C8904EBDD175815B3F159D9CF0A3409CAC6A4DF37AA' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\PSResourceRepository.adml'; Sha256 = '1C8163F8163797C4B91466A94207E356256B8F770A0C591C68CD1FADD015A79A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\PSResourceRepository.admx'; Sha256 = '37BCB0428C05343483E7B5AA2F76AD3F804BA87830526EC42E8F8A91736D4AA9' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\repository.dsc.resource.json'; Sha256 = '397798B79A40F7CBC6ED42C67EA4D4BC09664B702B3C0BE84622DD27251F42C1' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1'; Sha256 = 'E2C15A291C42A6A32D171BBCE4F8D3E8DCD4D8FFD261AFA38F3E870DD7833A6F' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Security\Security.types.ps1xml'; Sha256 = '3439DFE4443FE09983DFD857D73E430DCD588923E9AA394174A1C8F29FED2634' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\.signature.p7s'; Sha256 = '3DB2F058A8F27F3E7BE0E22E8258944F9A6412A379DFFC66F99F3E592899DEC4' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\en-us\Microsoft.PowerShell.ThreadJob.dll-Help.xml'; Sha256 = '6E5AA422BFDE0133D9FC12CAB32C404557CA7CDDDA1FF888BF69395595928003' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\LICENSE'; Sha256 = '296604F12546653ED97726DC5FC2F3945D4CCA1F07ABD2589F531647177B06FC' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\Microsoft.PowerShell.ThreadJob.dll'; Sha256 = 'F89AB468EC1329474288FB0FAAD81600005BE3DA88DC2B8A2631CFBDD64F394A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\Microsoft.PowerShell.ThreadJob.psd1'; Sha256 = '4E9CB7A6D8A94560F0025B807162BAAA9C4A6AF4254D3FA7E71B23E0DCC1FB25' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\ThirdPartyNotices.txt'; Sha256 = '296FF3E4A93BC8C20CA5C20D0E1A70B8C4622FADF0351A37845A63ED52585279' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1'; Sha256 = '331EEB650026F0A57731A128732A587091EA9DD6130C4561BF659EBABD973A41' }
        @{ Path = 'powershell\Modules\Microsoft.WSMan.Management\Microsoft.WSMan.Management.psd1'; Sha256 = '52D304DAFDA56A792D286AEBBC649EB61F63F952110DE23B24007F85298C9284' }
        @{ Path = 'powershell\Modules\Microsoft.WSMan.Management\WSMan.format.ps1xml'; Sha256 = '5477D60197781A21F44DFEE64014321CA01E5751503F0F39B65C8E999EC56FFA' }
        @{ Path = 'powershell\Modules\PackageManagement\coreclr\netstandard2.0\Microsoft.PackageManagement.ArchiverProviders.dll'; Sha256 = '5A140EB9BFB2EBB42F02E75DA9A408A86BA6034EAA27AC57A10A534011EFD509' }
        @{ Path = 'powershell\Modules\PackageManagement\coreclr\netstandard2.0\Microsoft.PackageManagement.CoreProviders.dll'; Sha256 = '50CB7269866EC2E3663221662FD1649A0C1B2736525D65231E29B39B25BB2467' }
        @{ Path = 'powershell\Modules\PackageManagement\coreclr\netstandard2.0\Microsoft.PackageManagement.dll'; Sha256 = '23689DD357312F0924305C612AA41BE0BD592AD9712FED70A3DA72A9C40EB712' }
        @{ Path = 'powershell\Modules\PackageManagement\coreclr\netstandard2.0\Microsoft.PackageManagement.MetaProvider.PowerShell.dll'; Sha256 = '8F5BFD7FFFFE4930AD035194447B8FB24257C8C799302F04879CD5D5211A38C6' }
        @{ Path = 'powershell\Modules\PackageManagement\coreclr\netstandard2.0\Microsoft.PackageManagement.NuGetProvider.dll'; Sha256 = 'C0579B5BCA0ADFE99DC17C253F4F00D669AD008A60854D2508BF6D79A886B4B2' }
        @{ Path = 'powershell\Modules\PackageManagement\coreclr\netstandard2.0\Microsoft.PowerShell.PackageManagement.dll'; Sha256 = '10D3F4E3AA47CFC3AAC0E94C3B20000EA73CB0062E5037A79FCBE932112EB0A1' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\MSFT_PackageManagement\MSFT_PackageManagement.psm1'; Sha256 = 'B7CD11228923E8747B04AE8A03F246F1490B4D51C8A54B41D26CCB20164FE558' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\MSFT_PackageManagement\MSFT_PackageManagement.schema.mof'; Sha256 = '8D9E6819AF5265B47DC514F82EEEF657449C2F3DC72CE4F4F8531FC2FCCDECF0' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\MSFT_PackageManagement\MSFT_PackageManagement.strings.psd1'; Sha256 = '50EE9087694A8325E0BC6FF4E5AE008984D46FF84CB9BCC6ED655CFF1A8547A3' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\MSFT_PackageManagementSource\MSFT_PackageManagementSource.psm1'; Sha256 = '56BD33242E6D59F02514EB3B902F65B83A3EA8EA7E44099F57892AB640823C25' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\MSFT_PackageManagementSource\MSFT_PackageManagementSource.schema.mof'; Sha256 = 'ACD658401A6A84F29E091F6549F4AD6BC6E16B71005F542E4BE558C40B50EAFA' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\MSFT_PackageManagementSource\MSFT_PackageManagementSource.strings.psd1'; Sha256 = 'AB2DD00EE1AB028EF4C506CAC98E5407FB866DA40720C232A3426ADBB57EA67A' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\PackageManagementDscUtilities.psm1'; Sha256 = 'CA8EA0F3E2208FDEDD51C2F282EA9E9A50BE7D8A38C56EEF0141191F7E484776' }
        @{ Path = 'powershell\Modules\PackageManagement\DSCResources\PackageManagementDscUtilities.strings.psd1'; Sha256 = '24E1182E6F6E3EDDF2528EC6D335E0D584CE37995B0D849B5DD5F5EE75A558BB' }
        @{ Path = 'powershell\Modules\PackageManagement\PackageManagement.format.ps1xml'; Sha256 = '6CC6DA35A87357E213FA7A2CD0FAF9B1DB1BB83BDAAF9F73C952FE9AD2BB4596' }
        @{ Path = 'powershell\Modules\PackageManagement\PackageManagement.psd1'; Sha256 = 'EC633E756164C26D1154FAB722648E2737F3650399856D29C089F0C25B190D33' }
        @{ Path = 'powershell\Modules\PackageManagement\PackageManagement.psm1'; Sha256 = 'D484E31593FE26C8E670F8A0D72D4400A3E8EB75F587DF4B11554B8C000E128A' }
        @{ Path = 'powershell\Modules\PackageManagement\PackageManagement.Resources.psd1'; Sha256 = '734BFFF81999A08B4145399A6284B00E46F070A7038BB4C82AB79165FF15F543' }
        @{ Path = 'powershell\Modules\PackageManagement\PackageProviderFunctions.psm1'; Sha256 = '481FDED09BF8A376EC4BD53CF34C0D66C8D8B1D31AB2012A768227F92B099156' }
        @{ Path = 'powershell\Modules\PowerShellGet\.signature.p7s'; Sha256 = '5A325787788B4E1935C2BBB66920EE0AD2852F7DF15E729800F58E2AB55CB1E4' }
        @{ Path = 'powershell\Modules\PowerShellGet\PowerShellGet.psd1'; Sha256 = 'E45C236694B878E17B6E9905DB4712AB3E7831CB19770E60CF4DAED7A0F55AAC' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Add-ArgumentCompleter.ps1'; Sha256 = '2A9E2FE5B3A3803C8EF088F0472EE87B8F9E2B676411B753EB1D4C184C17ACBD' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Compare-PrereleaseVersions.ps1'; Sha256 = '4E75DC4C3E55FED2ADECE0A04AB85F8054DC7D675132E692051C5131CFDAA3FE' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Copy-Module.ps1'; Sha256 = 'A8F98A4E72B42B91BCD001C9A5D8D29529E73E52A9A5806BBEDCC525118BF92A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Copy-ScriptFile.ps1'; Sha256 = '0DE22E41210940E0E23BFB2CAEAC553D37169DBD94995CDFF94749832455FC47' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\DeSerialize-PSObject.ps1'; Sha256 = '222541DC4592CF7F43E5591AA125FB870F7BA03133E6E09D0F8E72D3D6174974' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-AuthenticodePublisher.ps1'; Sha256 = 'F600823630950A323096D2184B83283BAF30972C579953D315215628B83377A7' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-AvailableRoleCapabilityName.ps1'; Sha256 = 'BBD1E4053348894A5833B08384AB693BFA71BCE1B48C59DBDF0E32C3A2D02A93' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-AvailableScriptFilePath.ps1'; Sha256 = '6570EA844DEB4D31B089338ABDF993672D65A33A899F7029523F906BD6277074' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-DynamicParameters.ps1'; Sha256 = '3003FF7EFF381994B1C4A2512A21995B92E7E53EBACAB3D39D8235B93A5F94C6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-EntityName.ps1'; Sha256 = '2295D634FBB65164624BCD17213E367EFA7BDC29832D83E9E039C788873F91CD' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-EnvironmentVariable.ps1'; Sha256 = '0CE895715896329B043D975C695EB9B6765539EBDCA866A3E54712131663E6EC' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-EscapedString.ps1'; Sha256 = 'E3C422D373FEF9A126BA68BB786E49ED4ADC1F22B81103D25BF34107C52791E9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ExportedDscResources.ps1'; Sha256 = 'B07B4EA6E71D13C8A17D45BF39842B056619DAF4236F6FAB0635CFA3807F8C2F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ExternalModuleDependencies.ps1'; Sha256 = '750E460B5C54D4032ED5AD23388C945EA44159AB5016BD6B04ECD3B54FF6A3E2' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-First.ps1'; Sha256 = '8E354ABDE76B3B6863E5889E9095EBF6EE10DB2114BBF60DE3E23D261BFECEE7' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-Hash.ps1'; Sha256 = 'B71B67D605FD3B67A90E59C6EC9AD73243FE64F98BC77BE63F969C3C9FE6C4CA' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstallationScope.ps1'; Sha256 = 'D383CE210E6DF1EABD0058D5172BD373626B814C012AF1092A74B4CFD81EBD3B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledModuleAuthenticodeSignature.ps1'; Sha256 = '316ADAA14B219EDEA8ECDF41DE5E68A55B79E9F8449096DE544E32EA9602B638' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledModuleDetails.ps1'; Sha256 = '70FEF5411A9027D7EE4D47076302B495788DD28B55E8203D994A4F99D520F450' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledScriptDetails.ps1'; Sha256 = '516A1DD12B14E784CCC3C88296F22192948DB278F7B31E5F435C6423E63AA1B1' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledScriptFilePath.ps1'; Sha256 = '1495E6690405C552DC1AECC854D578981B86B2AE96B47338F326B6B8E7AFB6BD' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-LocationString.ps1'; Sha256 = 'BB0D0F2FC54B5EB0D255E6044DC770F4071529BB0334F234B2F791D0BCC3E0FE' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ManifestHashTable.ps1'; Sha256 = 'D7291D047BE00CB6C6842FB0BE1E5B10E725B6C81D9AADE8080C6C76FD445B33' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ModuleDependencies.ps1'; Sha256 = '2E1A36BA3F38742EBC78058A9FBF2ADCFAD55AA30E9CB73230774AEFFA956E4E' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-NormalizedVersionString.ps1'; Sha256 = 'BE4A317569D3DB575AE748A035F2F40D31CCC97ABE5593C26B694330C3425D4C' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-OrderedPSScriptInfoObject.ps1'; Sha256 = '6FF8B2BAE3FD4D55D4CCA6301734FEEB0FED8C4F05BB38131658649D99B33669' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PackageManagementProviderName.ps1'; Sha256 = '087BEBCFF8B65F2A3985782FE5DBD04E69B20B412BA0DC9742CC32DB228C200A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ParametersHashtable.ps1'; Sha256 = '819F7D2BA1ACEC5774746DC81C3EB6FFA19DD191C9103DE408D417E35994BED9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PrivateData.ps1'; Sha256 = 'A6126D17B625BC8748064B7134D5CEB18AA16BC4F6C38F355C5E1788BA7CA90D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ProviderName.ps1'; Sha256 = '84E4BB8665983DEE26CFD2E61011574403FFCF73E84990AE1F081A6ED0159EA3' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PSScriptInfoString.ps1'; Sha256 = '0043A744D3403751B6D36AEAD22C147AB23C79BADD5406830F0B7942C58FB579' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PublishLocation.ps1'; Sha256 = '9422AA0071181D0EEE648C264CA380002AB73E97D3FF58FD3ED2FC2032D162AE' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-RequiresString.ps1'; Sha256 = '5029C4B1EC61ABF59C6CE354E037F2BB5F6E0D004DFAF8E1F160BD25A3985552' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ScriptCommentHelpInfoString.ps1'; Sha256 = 'ACEE6D8B12CB2185F1E52B40205841864DB6619C8B369D511E009AA6118FAB59' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ScriptSourceLocation.ps1'; Sha256 = 'D8A9F4C97261DEF237197763B1933C590E44EA2388F8D0BE83C7D46F5FAE6F60' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-SourceLocation.ps1'; Sha256 = '75966DAEAB082A8BE538DD0A53852709CB39F5780EF8461FCAD02B1D6F383C51' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-SourceName.ps1'; Sha256 = 'B01C1639C5BE4373BB4517B5278A4B4B305600E356D2E99BCDD722907E6F60D2' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-UrlFromSwid.ps1'; Sha256 = '0B54ACC59888E92D3526F1EB413CF34AA126B79D9D6DC7606310EBA4F3F7449B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ValidModuleLocation.ps1'; Sha256 = 'FDB98C2B76535DA589DC286AB4C89EFB39849A61D2A3E3F416B29FF9142D9965' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\HttpClientApisAvailable.ps1'; Sha256 = 'BA03589C7991EEE258C63D3401F64BE82732937DCC210DECF3D8E9E3E31BA86D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Install-NuGetClientBinaries.ps1'; Sha256 = 'C987F343A562A7ED2FDD14AD53A554A135BFFD335B0F4BD83DCF0358CCA39424' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Install-PackageUtility.ps1'; Sha256 = '0CF2D62421DBC27E059A5D62FF19D1F2C15C52D89DBF56B9134EF1D3D66859D2' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Join-PathUtility.ps1'; Sha256 = 'CA034C229D52FF6C155BB972C7FC3D1D1AC2139226D70F492C6F6F92FE136D21' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Log-ArtifactNotFoundInPSGallery.ps1'; Sha256 = '0EC464669872C67FC67F2674A1B913CB384F712AE814F6F88D04DCEDCDAA78F4' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Log-NonPSGalleryRegistration.ps1'; Sha256 = 'A84904FD380131E6B7C0B1EBE2847A6A0FEE3E47B212E4528431F155B6BBF18A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-FastPackageReference.ps1'; Sha256 = 'D5501293EF8AA09618A3AF172A7300CFEEDB619D61FE20C7E896894B8111FE52' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-ModuleSourceFromPackageSource.ps1'; Sha256 = '7C41EAB6641D1F919FB38E62F3D53AEF7719CD55FC213F4D244DFC6676DA37EF' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-NugetPackage.ps1'; Sha256 = '0526F4B5E7B71346C70CEED003E654AB81C5796A4D6E310D01B2FA242AE019CE' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-NuspecFile.ps1'; Sha256 = '61F404FD2997B725BFE49A3EBE31618AD941F58BDBBCD45290AEE67B11813258' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-PackageSourceFromModuleSource.ps1'; Sha256 = '9B0661115EBAEF77001B94EAE6DB2BF167BB2D1054974ACA82ED7E3948942C31' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-PSGetItemInfo.ps1'; Sha256 = '2511388BFCC83A999E5F65ED3D6A4659ACEFDCC3327DEAA34B34039FB0D977F8' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-PSScriptInfoObject.ps1'; Sha256 = '98C701B3A7C62074D98B894A92D69715764B8955C009B3A5AD801AC898E9BEA6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-SoftwareIdentityFromPackage.ps1'; Sha256 = '055076F11A0CF22843917250584D9A5D3126BC6D99295C60E70614CB0ED51237' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-SoftwareIdentityFromPSGetItemInfo.ps1'; Sha256 = 'EC2571B95CE45F38661164C8FA841AD1C67889D93ADE11A5B52165C1CE25A490' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Ping-Endpoint.ps1'; Sha256 = '6205BD4333E447691CB4608D48DF0585314181486E587FC64C8E04C08C691CD9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Publish-NugetPackage.ps1'; Sha256 = '1580D9D166D8E28842EF71DA9C7F64CC1BEE9DE45C1FE8C7733048BA564D170B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Publish-PSArtifactUtility.ps1'; Sha256 = '2EACA7DB3D1AFFE4F5087F260862DFB2B21E60770A1E1B7CF76808BF099EEBEC' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Resolve-Location.ps1'; Sha256 = '54008E56B6F5BFF8234DFC2B17399190A2D22677940BE42551EFC98EAFEC8813' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Resolve-PathHelper.ps1'; Sha256 = 'F86E10FC67019EC130CD22EC6AF34E3034BC0E3003264F3289FF8646B2737F30' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Save-ModuleSources.ps1'; Sha256 = 'D5BA66DAA76D99666552C6A7309833B5F6478BC44E4164C03144EEF8E3EC22C0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Save-PSGetSettings.ps1'; Sha256 = '6C1EEACD7AED50B1CE4760BB0371EEB4973157A78B523CF4FCC674EBFE3E00DC' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Send-EnvironmentChangeMessage.ps1'; Sha256 = 'F48CEBC9896EE50A280DBCBBD93518371C86BF099C45ADA39202E0E2140DB1C7' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-EnvironmentVariable.ps1'; Sha256 = 'C9FAC1D04F20FED00A061193632F1D91B4015D508636259F624302D4CC1F2673' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-InstalledModulesVariable.ps1'; Sha256 = 'E69D890EE26D538C48799D8FA7A77210B9FD993C4E06D3C1F053F8FF3FC56443' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-InstalledScriptsVariable.ps1'; Sha256 = '01B150B40CBFF61DBB48AEC6AF31BD92997917FD3A2DBC4722A47494B81D466F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-ModuleSourcesVariable.ps1'; Sha256 = '3930F5BADCF18CE6B1B0E7C35C65833CC74E1011E4836BFF2F9524C3CF5BBAF8' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-PSGalleryRepository.ps1'; Sha256 = 'F7EFAE5AD42AFB2D1DCD44E89EAD267AF12AED122D9B4AB41B8B4083F83EA962' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-PSGetSettingsVariable.ps1'; Sha256 = 'F23CC3D2549D5C130D1615C7FEB4D185DA88BE2CBE2608483F287609A52A6530' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-EquivalentLocation.ps1'; Sha256 = 'BD9C024ECFBEFFE77E7A8F5AD22F75FC7B4EAC76FDDBF754F35BCEAB2704B36B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-FileInUse.ps1'; Sha256 = '46422FE1029A4C78C06D80BC6DB77082DF14C6B2BFD8E783EB5F08D12063133B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ItemPrereleaseVersionRequirements.ps1'; Sha256 = 'DE19748C3E9D50C060491962282633B51C39E0CC4C88869B951F65816B790084' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-MicrosoftCertificate.ps1'; Sha256 = '87FE639C9DEA42CD6996E5F2712700E08C04895022F1D8FD95897BF0BB416A15' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ModuleInstalled.ps1'; Sha256 = '6B81E611157068E777320FDA9B7F7717B0EDA8203D2F690CFA15E7C9498A39E8' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ModuleInUse.ps1'; Sha256 = '3E6EFE4DDFB37D0001CD788315D93B37727CBDB9097120A7556812B9BA70D549' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ModuleSxSVersionSupport.ps1'; Sha256 = '4BB154A91EDF236170C476360CF19BEC6E6455D8A4A68E84917D02903A8A3442' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-RunningAsElevated.ps1'; Sha256 = '330D9036BC666E740D96E77C499DCD82DFF19973CBF3854A83A2889C853506B2' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ScriptInstalled.ps1'; Sha256 = 'C158DB9BD74E06E4F0F547970157E1BA75253082B7F3273DEF9524CD55B8925D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ValidManifestModule.ps1'; Sha256 = 'F0B95C643A414B6B291EE087882EB6FFDDEEA37CC893A40E54A191C2D9BA2AC9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-WebUri.ps1'; Sha256 = '641EEFE13C1128DCB9148EAA8D2A252A460D7C8F2DD13831AA1B71DE0504FC48' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-WildcardPattern.ps1'; Sha256 = '1BA3771EDD4F4D8F47F47C4FD628D735E4DA87F6499B82B40C6400463C70C916' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ThrowError.ps1'; Sha256 = '94BF23DDE3268943D095FBD621A13314B6B16B37638F49C662E871A3D046D682' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-ModuleAuthenticodeSignature.ps1'; Sha256 = 'F64AFE26E55F28103D38A066AE1C3889832F03399283BD959009BFAAF2F4FE59' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-ModuleCommandAlreadyAvailable.ps1'; Sha256 = '8C34D98D085CB17C5E1F6E5C55D58B82A8ADAB9431472001E2CF2146F1D80349' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-ScriptFileInfoParameters.ps1'; Sha256 = 'F47A13AFD5B56710DE6345BB9E0ED3058BB8EA05CD1F3A3FE14972BA64FF3FEF' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-VersionParameters.ps1'; Sha256 = 'C52F66C6DDE7B6236D3CCDFDA72E6A5C802629113257488B887BABF6D6D4CFBA' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndAdd-PSScriptInfoEntry.ps1'; Sha256 = '3BA00FE54A5923C9366223D07195B9A8CD25EAADA873474629FAE1C2CB8909D7' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-AuthenticodeSignature.ps1'; Sha256 = '4870E0AA05B4A5DDE929C0880A6B33154DC437B003DEF9BB837ADF4C70EC10A0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-NuspecVersionString.ps1'; Sha256 = 'D9D8E593146BE38BF2D50E3A8F88D8415D1F05068F390505AF2B73CEBA9D1E5F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-RequiredModuleDetails.ps1'; Sha256 = '0100E8D2F90B64793B7C9ABFE7D8E8C7B2C117C107F4EE39697101DFE4796CA8' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-ScriptDependencies.ps1'; Sha256 = '5979AB240DECDD3DE130A42824D63708616730EAFA607598888628ABFDD968F1' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-VersionPrereleaseStrings.ps1'; Sha256 = 'F45EC916E8235BA714466AAC9363B58BE4DB9915CA02ACCCCF29B41917387E5D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndSet-PATHVariableIfUserAccepts.ps1'; Sha256 = '1B622AA3A29CE6FE2FCE07BC84968860EC4B595A77F1AC0854FFF87A5AEACEC6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\modulefile\PartOne.ps1'; Sha256 = 'DA7BC8F7078EFA0A4F5C4B9D5E696FC1273D7297F01234FF98825E42B028815D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\modulefile\PartTwo.ps1'; Sha256 = '6AFC21DCC8C8AB978CA5FA839DC7394C151AC7E465939AFC9CA76F1FA5C07EE7' }
        @{ Path = 'powershell\Modules\PowerShellGet\PSGet.Format.ps1xml'; Sha256 = '3491F82153367157035E29A5CC8A4695AFFB2447193C7DFBCF73D689BA45032E' }
        @{ Path = 'powershell\Modules\PowerShellGet\PSGet.Resource.psd1'; Sha256 = '2A08B88A0D9E192CAC2D62E45A52ED03216AB39CABB5E32C0ADEC6CD4EA2A173' }
        @{ Path = 'powershell\Modules\PowerShellGet\PSModule.psm1'; Sha256 = 'CF4E6C2AA6874795E709E51851E8C52706558A3A396833DFE38C736AA0DE6EC2' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Add-PackageSource.ps1'; Sha256 = 'F397CF6A4ABD54BBED86B837D91A8E45B84AD87BF73F82E4EB7738E57FB84A47' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Download-Package.ps1'; Sha256 = '0936A7B30AA55810F654E271E08CC4E170E87B7D26FC8EC883BAC4158DC4147C' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Find-Package.ps1'; Sha256 = 'C62736BF7115DB36899A11F3098E56EC8BC52627153878ED53010B66D8EEC53E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-DynamicOptions.ps1'; Sha256 = 'D7C5E9882409779163C8FACB72754338F23639299EBA767E7BF692053817B305' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-Feature.ps1'; Sha256 = 'CC62D7C7FCAAEB073B611782067FBDBDA44D90BFF1CBD095A696942DA5605A75' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-InstalledPackage.ps1'; Sha256 = '9409962DB091E40452031861CBF27E8227B98F5758982BC87732F6490DF5537B' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-PackageProviderName.ps1'; Sha256 = 'C21466F12FB0D26EB7B1E78E49E02001B144B4930CFA0F17B560837B355A487F' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Initialize-Provider.ps1'; Sha256 = '3DD47A965B9E409FB3738C61F012E634176267A184FC679CBDC8AA87FA71A4A1' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Install-Package.ps1'; Sha256 = 'DA7386D6C8DA8E758F426CD624F81790A38E66291ED95757B29BA0F37954E10C' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Remove-PackageSource.ps1'; Sha256 = '7115886AAF33A0A42BB9672C483298A216D24F3D65A26688D5572F807C7741DF' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Resolve-PackageSource.ps1'; Sha256 = 'E1FBDAED0EDDD543E18452EAC015F1715B0F14B8A4750D9C0371C51498616626' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Uninstall-Package.ps1'; Sha256 = '83C514AC8916275F72B387051790F89B67BAEC7175FC32D7C16B2CC01886992D' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-Command.ps1'; Sha256 = '0F4BFF7EB0163D9E1C1FF8BEED6B75961E37D4E93A3DC4213BC377013561755A' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-DSCResource.ps1'; Sha256 = '08D37C573A998E80C45B9A49217CDD6F3565BCC22F58631D0FB599A77CDCC98C' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-Module.ps1'; Sha256 = '90436CB120D83A187A6AA704C3573B0E07ECA0B7FC4BC75DBFC93BDEE7EB876E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-RoleCapability.ps1'; Sha256 = 'D12C99CFF4297C02E96C37B35A42E1119A8F5807235BC0401DA959ABBF53AF95' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-Script.ps1'; Sha256 = '36679F754B1E5E2E3FF9AEE84A6434C2530139031F5885C29715C351D40F091E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-CredsFromCredentialProvider.ps1'; Sha256 = '463C35D1FD0BFD71F324A0E5483985B30763A803BC5E7D7474C2D753946EF4A9' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-InstalledModule.ps1'; Sha256 = 'E3AC6997BF3980EDCC419457C8B4BA4D78D2A02E1D583752A8BC7D9C09F48397' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-InstalledScript.ps1'; Sha256 = 'BC221A336471CE9C57F43D6064E9BBF70C7D8208E42860E36759F82B209E7BC8' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-PSRepository.ps1'; Sha256 = '1A27CFA32183D572B549755937F0B0ADD5CF41F33554046C51F4471E185DB88C' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Install-Module.ps1'; Sha256 = '1B73AB48AAE7B84A7AF138BBEBC6578E4D9EC3293A6398AC8D6579256B6EEC4D' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Install-Script.ps1'; Sha256 = '91C4948A394406FCEECAC97C544BC1C728D58DBB5E34A2930433F5237BB22804' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\New-ScriptFileInfo.ps1'; Sha256 = 'F815CA5F3CB6B9940097CB71FBCD08FE1B589E16532D3E44BAE9DEEE7E3A77E3' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Publish-Module.ps1'; Sha256 = 'DE9C08E9AD4B82F6538D14A1B6FACD9F56C6567264147B620A1106D5E9606A98' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Publish-Script.ps1'; Sha256 = '894C15C676244395D2796D2325E104EFF1A8E1C4CAF3BFC740EC8F6271FE7026' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Register-PSRepository.ps1'; Sha256 = 'CCCDE856391467CD2F5BE1DF02496D45173D808B74788AC82FED855BC5AD833D' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Save-Module.ps1'; Sha256 = '2AF1E588E28F1416CDD67189FAE46864D2A456D33CB11078A3A5DDE383C1D4F6' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Save-Script.ps1'; Sha256 = 'E93139265814BD41B92133E8ED7F86383B7552411F6E63819D22318EC2337ABC' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Set-PSRepository.ps1'; Sha256 = 'DECE1E5190162BB8585662B6D2D950F32F87735B7EA5DA52516B87C931024D9A' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Test-ScriptFileInfo.ps1'; Sha256 = 'AD72859794106BF2E1E4D422C223679A798D9DF3B9BD7E10B0750892A1FDAF86' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Uninstall-Module.ps1'; Sha256 = 'DDC746C160E3F3DDDBB9C3259D884FB4599148D6A43D626DF0A71D8E58236E03' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Uninstall-Script.ps1'; Sha256 = 'E850DAE9DCD7E9507A9776F5C0C6781DDCFC5D7BEA22C49026A0253450DFE11C' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Unregister-PSRepository.ps1'; Sha256 = '80B49E00AA5BBD9565758F0D1FF7993C314C9AB2B0BFCC3E8B37E5DCA51054E4' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-Module.ps1'; Sha256 = 'D41A8220E132CF97E7984B6F3ED6192EE2419444729F9DA08FDF7773A28FC43E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-ModuleManifest.ps1'; Sha256 = '18FB2743D62CD7C678A8C3CC91478E5B42756C38C019F9677716A73BC18C940E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-Script.ps1'; Sha256 = '72556E388BEA8237A84B96393259EAE0B23FCA8530449A92D63CEB5AA979F9F2' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-ScriptFileInfo.ps1'; Sha256 = '32889DB1980D284F253F51DB7F53C73BFED5FF81416807689CE2EDC52052A943' }
        @{ Path = 'powershell\Modules\PSDiagnostics\PSDiagnostics.psd1'; Sha256 = '15BD3A17D5966A62A024BC5461A2076BF10E5180C3D373BF61E8585499D0E2F6' }
        @{ Path = 'powershell\Modules\PSDiagnostics\PSDiagnostics.psm1'; Sha256 = '5AB483BA186564A93E592FCD5902527085B8FC6CEF86C9770E62D2D6D367E6F8' }
        @{ Path = 'powershell\Modules\PSReadLine\.signature.p7s'; Sha256 = 'ECDF2C3BC44D32AF003FD81BEF96E83F19D7EFC9658C07F7D78687F105F721A4' }
        @{ Path = 'powershell\Modules\PSReadLine\Changes.txt'; Sha256 = 'E18C4D35A40A544877378B36B7D86B5C79DAED0C6E7A55C3027C4F0F998426C0' }
        @{ Path = 'powershell\Modules\PSReadLine\License.txt'; Sha256 = '25C2FDFCDC653F65629233F5EF217A83287733D3C0299C207B0BCA865508C463' }
        @{ Path = 'powershell\Modules\PSReadLine\Microsoft.PowerShell.Pager.dll'; Sha256 = '451994C3D3E38D939B4FA5F8594D0207840F45E7A210AA75F81AEF85AA17C592' }
        @{ Path = 'powershell\Modules\PSReadLine\Microsoft.PowerShell.PSReadLine.dll'; Sha256 = 'F8E3A5B7E3E8CAD2130CE10647564A2A0EA15D98DB8A0CC8D589F80154C108E2' }
        @{ Path = 'powershell\Modules\PSReadLine\net6plus\Microsoft.PowerShell.PSReadLine.Polyfiller.dll'; Sha256 = '6D33EA289B405C64BF5DAA9C59E459596CAC59ECE399D0D215EE9F3D46AFD675' }
        @{ Path = 'powershell\Modules\PSReadLine\netstd\Microsoft.PowerShell.PSReadLine.Polyfiller.dll'; Sha256 = '2E63DC86D9240243CCFB07DA5D0B4FCE2BC5CE5F9952658A7CE68C26BCD3E14C' }
        @{ Path = 'powershell\Modules\PSReadLine\PSReadLine.format.ps1xml'; Sha256 = '1CA887463598D38AA18236A97A4193B2228D1D8434FA73CC8C7932F42A0565CF' }
        @{ Path = 'powershell\Modules\PSReadLine\PSReadLine.psd1'; Sha256 = 'DD8766BD4DB0C1D17111B81D145D32448F61F48451D51C780A79BE9CA98D837E' }
        @{ Path = 'powershell\Modules\PSReadLine\PSReadLine.psm1'; Sha256 = '9BC0252F616067CA5EF1D0328EC0B97C7D31C757F9FC80ADEE234EA6132A9C7E' }
        @{ Path = 'powershell\Modules\PSReadLine\SamplePSReadLineProfile.ps1'; Sha256 = '53B518B3D72AFEB6C8A3F4ABF079C93CEBAF7100A12C93668B83A4D4BCD45795' }
        @{ Path = 'powershell\mscordaccore_amd64_amd64_11.0.126.57004.dll'; Sha256 = 'B4AB0E8B78D7D399AD9457C72887440F63DD117BB668A4396EC1CA2D35F0FF52' }
        @{ Path = 'powershell\mscordaccore.dll'; Sha256 = 'B4AB0E8B78D7D399AD9457C72887440F63DD117BB668A4396EC1CA2D35F0FF52' }
        @{ Path = 'powershell\mscordbi.dll'; Sha256 = 'B659E3854164FCC7ED34394D6F7E0CCFCC78F017CA886C827068D03352ABDF2F' }
        @{ Path = 'powershell\mscorlib.dll'; Sha256 = 'F9E6ED102FD52A928DEB32BAECB99335BA3BCD7E709CA5B06F6003016EA430F5' }
        @{ Path = 'powershell\msquic.dll'; Sha256 = '5048AFE18F0269735B89913785EEE8BC4B33F43DC6341E5A639F30FDAE18FCEE' }
        @{ Path = 'powershell\netstandard.dll'; Sha256 = 'E5A97AFAB97F83BF82928BCBCC7CB37A6DC0626B21F790D9256BB7C2B2D603FD' }
        @{ Path = 'powershell\Newtonsoft.Json.dll'; Sha256 = 'F534300E746BAD73D1092D03131CC7248CC28D5EDBDE33950D4B3D8079207869' }
        @{ Path = 'powershell\PenImc_cor3.dll'; Sha256 = '0C435A59C83B01BAD72629FEF7A717387DD963AD495BB9A3D1DDC782329493E7' }
        @{ Path = 'powershell\powershell.config.json'; Sha256 = '98C0E5B6EE17EB8B8F4E4940C2B2528689CEC8470DB4BDE427AD16D90D6A52D4' }
        @{ Path = 'powershell\PowerShell.Core.Instrumentation.dll'; Sha256 = '3D341B3E9C71A4A843EDA0FE0D0D1B5B604F4BEABD64AC4E57C5B5D313C4428C' }
        @{ Path = 'powershell\PowerShell.Core.Instrumentation.man'; Sha256 = '8B2585E50EDE697905DFDB8E3878DA2AB42039135BA23E377207CC8D96E8125F' }
        @{ Path = 'powershell\PowerShellCoreExecutionPolicy.adml'; Sha256 = '2B8C4B7D5BD585431FBF918F223A9B932D80EB9703A1976A1CE3492D4DD26966' }
        @{ Path = 'powershell\PowerShellCoreExecutionPolicy.admx'; Sha256 = 'EE8EB99C1E66009D95AF46E4F6C8F5C13563C9A0AD827E631149176A1B8D34D2' }
        @{ Path = 'powershell\PresentationCore.dll'; Sha256 = '61F0FEF9E4798A6FABD465322FBFCD32492E7EED9846A5E3328E51F422B5F9BD' }
        @{ Path = 'powershell\PresentationFramework-SystemCore.dll'; Sha256 = '09D03B6DFD604F3BB62BB4DEEA637D706D35CAD8F7A0E98618A06138E0B1061C' }
        @{ Path = 'powershell\PresentationFramework-SystemData.dll'; Sha256 = 'EF1462C8106306F2E14DB1185090307568710FCCB6EFB7056416C080D9D0D681' }
        @{ Path = 'powershell\PresentationFramework-SystemDrawing.dll'; Sha256 = '93830DF51A189B6DE10B564BAC3F9E5925990B4F85259E18ECD745AC2F685E36' }
        @{ Path = 'powershell\PresentationFramework-SystemXml.dll'; Sha256 = '7F5CA903B4846F0C51AF403E7A9D2412E1380CF9BCA140391934DF5A0629B7A5' }
        @{ Path = 'powershell\PresentationFramework-SystemXmlLinq.dll'; Sha256 = 'E7DA0D21426A05E1143EDBB3259CDAA61C0229FC121EBB649CCB378CCB555256' }
        @{ Path = 'powershell\PresentationFramework.Aero.dll'; Sha256 = '7B51BFAC4CF29FD0DE5B1AF2B61C593C94ED5B9841B7A1206DBA0274085DBA30' }
        @{ Path = 'powershell\PresentationFramework.Aero2.dll'; Sha256 = '0DFBE4A0B9503D461C194CEC3B9E43F40F0AAB27E3972A7BD76D1B28DA0027A2' }
        @{ Path = 'powershell\PresentationFramework.AeroLite.dll'; Sha256 = '06453695495251DFA2304AAE09218EB566613A011745EE327AB36912246C05A6' }
        @{ Path = 'powershell\PresentationFramework.Classic.dll'; Sha256 = 'C1F6654C6DFA08EBBF58BF8DB415B102812B6B2451FB31A0A8F8F202ADB0EB0A' }
        @{ Path = 'powershell\PresentationFramework.dll'; Sha256 = '283EDAD340A5818E71D54875EC7EE564C516E99031E4B56B967E92DC2EF24AA5' }
        @{ Path = 'powershell\PresentationFramework.Fluent.dll'; Sha256 = '94F92B1B4521B4E1E614BCC639E838D24A8EEAD36C516D9E510DC5FB974D6647' }
        @{ Path = 'powershell\PresentationFramework.Luna.dll'; Sha256 = '54FADA703C0B0E0258856F5FEA8D8B8723DBAD5A6CAA750F1B0AB9C6CD6BFFA1' }
        @{ Path = 'powershell\PresentationFramework.Royale.dll'; Sha256 = '672E30E287680DBF1133C8D0099F97F001AC5165DDB853D28C14EDD321DD2AB7' }
        @{ Path = 'powershell\PresentationNative_cor3.dll'; Sha256 = '60DF3D225EB314900ED5F8B2F34672B695F5DC78BC6A7E84AAEA4F7838233B8E' }
        @{ Path = 'powershell\PresentationUI.dll'; Sha256 = 'CC00EEF033BD380F6AF6C7D775D847C57D9984B18F971289AB63BB7B6A64B54D' }
        @{ Path = 'powershell\preview\pwsh-preview.cmd'; Sha256 = '7A24CB96B62009CFFB38C85B6ACBF48A5DB5746459B85FF3E727BD952FFD8832' }
        @{ Path = 'powershell\pwrshplugin.dll'; Sha256 = 'AB16ACC15BFE2EDC54793CF363DAA7C786317B592DCF8DEE33E1D433D8A254A5' }
        @{ Path = 'powershell\pwsh.deps.json'; Sha256 = '3586F31A6FAC6B5C0CA2C4D5956335F8412607D22BB6A339B917FF718DA00825' }
        @{ Path = 'powershell\pwsh.dll'; Sha256 = 'A4C5AA7B1A71B4AB8A0BA9C78FE6D51FDC89387FB5B5A50D4EC1145380D023D8' }
        @{ Path = 'powershell\pwsh.exe'; Sha256 = '1D95A10B09D3D2DE2AFBD95B2094A7DE1C4C7196381B73C4A47CB3338109861D' }
        @{ Path = 'powershell\pwsh.profile.dsc.resource.json'; Sha256 = '378030311FCDD7A8D6C401142275BAEB6C031307EC2E12F51399B84851906380' }
        @{ Path = 'powershell\pwsh.profile.resource.ps1'; Sha256 = '157C04EDF68EA5BFD1A5D5A77CCD262FC2DDBAAC3DFE9D3DFD4231353ECC298D' }
        @{ Path = 'powershell\pwsh.runtimeconfig.json'; Sha256 = '8B4A0868E6430B9550F1BE59510C9CEB5D9A543D64204356E8CF9E8F059FA7D2' }
        @{ Path = 'powershell\ReachFramework.dll'; Sha256 = 'B7560A26C2CA9E8D373F424243C76A5AF760B0264C8CC89591CD12427C301AC3' }
        @{ Path = 'powershell\ref\Microsoft.CSharp.dll'; Sha256 = 'D374A87E92991006E9CFA9F830178F6EDCE273FBE964CDFD9B753C80CDBEFB4F' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Caching.Abstractions.dll'; Sha256 = 'C82446E3777B03029C8D90CBA96FE8A273D487BEF16880C7756389EE56D86A6C' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Configuration.Abstractions.dll'; Sha256 = 'A034AD33426F9694E21D04842459A2AF0F057152B6A80298B538B1883FEA1EBD' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.DependencyInjection.Abstractions.dll'; Sha256 = '9A21CA3D578522BEC6B6B181186F4FE256D65CAA7D9D0B89C9953896A2DCCA19' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Diagnostics.Abstractions.dll'; Sha256 = '33C2F46C20372AC7648EA52AB17AADEB561C0641DF8B1C20FC4CFFB1F723F768' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.FileProviders.Abstractions.dll'; Sha256 = '89B9B66A10CD3B8C5D7ED5C72E3498D6D4106DB6BA437844F6031B0DC717F4DB' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Hosting.Abstractions.dll'; Sha256 = '881825076D402643B8D3C452ABBF42EAB4C29AAA4D8C910101EA8CFA9C6F9B1E' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Logging.Abstractions.dll'; Sha256 = 'B24280F727E854C3DB1D8787DCA12FAA5016BF49FF5C7A924E4E34EF12F5FC8F' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Options.dll'; Sha256 = 'DF4A9E303DCF86DA493C0F00D07F895C8C6C14E180D76BACC1DD8E8C094CBDF8' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Primitives.dll'; Sha256 = '9ACB64F95323FEB88BE0B3BD556A526F7B70CE79EBDD8825D970A40A6527D98B' }
        @{ Path = 'powershell\ref\Microsoft.VisualBasic.Core.dll'; Sha256 = '36F1823D236C1BDD139E078521634CEEF0C93849EED820CC4C0D937101F883F6' }
        @{ Path = 'powershell\ref\Microsoft.VisualBasic.dll'; Sha256 = '466D1570698E4D16E1AD0B34C93AE2AF1B3ADC9AF5A8F3447841DFB89B6ACA3F' }
        @{ Path = 'powershell\ref\Microsoft.Win32.Primitives.dll'; Sha256 = '1FC6939203F8045C217098DAB578F1EE6EB3D3BB8297D34CB117BF5FC6D00624' }
        @{ Path = 'powershell\ref\Microsoft.Win32.Registry.dll'; Sha256 = 'AFBEDCC588F1B5E21E77C96261070067391B03A18FCADB1FFF28DDC58F283258' }
        @{ Path = 'powershell\ref\mscorlib.dll'; Sha256 = '0ED6C49C4ABBF0AFC1259B1DFA4FA58651127F80683F6801135D4D03B93EDCEA' }
        @{ Path = 'powershell\ref\netstandard.dll'; Sha256 = 'E5A97AFAB97F83BF82928BCBCC7CB37A6DC0626B21F790D9256BB7C2B2D603FD' }
        @{ Path = 'powershell\ref\System.AppContext.dll'; Sha256 = 'A162B28950F206E8DC702937F1E6127A27EB9DFB2E86C4F95AA790241832BE61' }
        @{ Path = 'powershell\ref\System.Buffers.dll'; Sha256 = '70D102A7B0DE1E60B9E2662DDD323BD7DEA78DDE60A0CCFAB75204F0DF9A1795' }
        @{ Path = 'powershell\ref\System.Collections.Concurrent.dll'; Sha256 = 'B68673D625AAC39466261CEC8085814C5291C7C4A5A88A429676D2E68F2B5F2D' }
        @{ Path = 'powershell\ref\System.Collections.dll'; Sha256 = '9698F7598EB6A4ACCD2DFAC0DC86B10693DBD0E31319F49A6B27DBA051DCDF26' }
        @{ Path = 'powershell\ref\System.Collections.Immutable.dll'; Sha256 = '9EB3F2A1DFB5DE2122D50F92734DF6B316DBAF61FBE84305EE58C9389F447B46' }
        @{ Path = 'powershell\ref\System.Collections.NonGeneric.dll'; Sha256 = '8E7840171C91E57306C44764ECA11C047911963785B0107BA447E4795FE236F0' }
        @{ Path = 'powershell\ref\System.Collections.Specialized.dll'; Sha256 = 'FEA8E1658AB9096B26CCF1B50A0DA2452CB1D36AA4EA47A8BB6D58CF7638178F' }
        @{ Path = 'powershell\ref\System.ComponentModel.Annotations.dll'; Sha256 = '138C805461DD94300780512C21C4D6889744E3B5D8041C0A5DA5F597602BBA03' }
        @{ Path = 'powershell\ref\System.ComponentModel.DataAnnotations.dll'; Sha256 = 'DD1DA6F192F8B09351962B0575B30A5F62C871EFFA8441E21210D309A30413A3' }
        @{ Path = 'powershell\ref\System.ComponentModel.dll'; Sha256 = 'F5337B7A9B6D7D22C8163A4E78AA05606690994040B9780959BBB8DB283F203E' }
        @{ Path = 'powershell\ref\System.ComponentModel.EventBasedAsync.dll'; Sha256 = 'B2A8A08C7900784C05C3033703BB10EB12126D07B19E1A5B87B3D9B925843192' }
        @{ Path = 'powershell\ref\System.ComponentModel.Primitives.dll'; Sha256 = '0276DC432744149EBC55B10E62C144802BA179EA53158E621D6D7EF0C90773D8' }
        @{ Path = 'powershell\ref\System.ComponentModel.TypeConverter.dll'; Sha256 = 'A230DC54DA06BF4AFD8B994A8DB59664A3B2F91F66281D6B8612C76D3F6DEFB7' }
        @{ Path = 'powershell\ref\System.Configuration.dll'; Sha256 = '63BDDE2180B300CA52B3CAB444AFE1A191BEA028F58D75454CE4BFAEE7670421' }
        @{ Path = 'powershell\ref\System.Console.dll'; Sha256 = '6F27918FB008AA6DE33097D717930A4B88E7C230A8D96F4774BAA0222899CB01' }
        @{ Path = 'powershell\ref\System.Core.dll'; Sha256 = 'F681FB3654B84937430BC6D21B731379A497DA1A381136D2339F11141FA05E09' }
        @{ Path = 'powershell\ref\System.Data.Common.dll'; Sha256 = 'B2F2EF600402F13DD378ECB880107B1855480943C0A95F918E90BF7F9C980510' }
        @{ Path = 'powershell\ref\System.Data.DataSetExtensions.dll'; Sha256 = '135723731E29068C1236C1157BD84229E62D569261D5664FAB460541CC2C9C17' }
        @{ Path = 'powershell\ref\System.Data.dll'; Sha256 = 'EBF8904486C5D0FEE5CE5BC8DAE003877E85E200165F5DC0FE4E4F01FFDC64F1' }
        @{ Path = 'powershell\ref\System.Diagnostics.Contracts.dll'; Sha256 = 'F1CBEABFB39282C93D564B1C4E9E9DDDB7A8C8A6390B45EB5B4523D8B2B31634' }
        @{ Path = 'powershell\ref\System.Diagnostics.Debug.dll'; Sha256 = '50884308A5D2BD87EFC64A57446376E60CA894FAA16B59E723EC3FE222D0434E' }
        @{ Path = 'powershell\ref\System.Diagnostics.DiagnosticSource.dll'; Sha256 = '18C85FCEDF184E06CDB3E24783CB784CCFF124F33DD9AAA0DB0E08ACB8ECF5F4' }
        @{ Path = 'powershell\ref\System.Diagnostics.FileVersionInfo.dll'; Sha256 = '5BCD5461738C079DDDA51584B015DC575B29D95A45D59972BE9DDA440D55B64A' }
        @{ Path = 'powershell\ref\System.Diagnostics.Process.dll'; Sha256 = '55A0D7A2CDC9F723E055A9D41B1EFD1188357CDDDCC9BB87D446033F34534BEA' }
        @{ Path = 'powershell\ref\System.Diagnostics.StackTrace.dll'; Sha256 = '5FBD0743FD6165724A06A169A8EFA4DE22CB3EF5C435C2FB6D93C721C66E6CEC' }
        @{ Path = 'powershell\ref\System.Diagnostics.TextWriterTraceListener.dll'; Sha256 = '01AFF43B50AFD41009BEA43A30A7446D19D7E5A60B1138B7D2BF1CD7829E4FE4' }
        @{ Path = 'powershell\ref\System.Diagnostics.Tools.dll'; Sha256 = '04965D02AC79875E2CB527C7664E022D2CA2E848097FE07C94C165FDC76D6034' }
        @{ Path = 'powershell\ref\System.Diagnostics.TraceSource.dll'; Sha256 = '391A6605814A26D9B18CB858E9081FB7FEAE34A99244FCC5E453EA43DB25FF05' }
        @{ Path = 'powershell\ref\System.Diagnostics.Tracing.dll'; Sha256 = 'F968CF9F35B22983EF419FF32BEF54BA7B73210BCFAE7E343CF5F87F8DAB8503' }
        @{ Path = 'powershell\ref\System.dll'; Sha256 = '0F3766F8EAC0C28FC84A3B1DAC1B87F2D38B5C6B3ABD056590398BCACEA802ED' }
        @{ Path = 'powershell\ref\System.Drawing.dll'; Sha256 = 'F19583CC7276E5E743303C881A19E835BF45FBA74540A3D47077E1126C826777' }
        @{ Path = 'powershell\ref\System.Drawing.Primitives.dll'; Sha256 = '4E40D1CF20D3DCBF05CDDC69379E7410E12AB13D42C27E29D2D2BDAAA3F2581D' }
        @{ Path = 'powershell\ref\System.Dynamic.Runtime.dll'; Sha256 = '58473493C44979B2523E636245FEA309540D27CE1F22F172B0E4E3142D95A0F9' }
        @{ Path = 'powershell\ref\System.Formats.Asn1.dll'; Sha256 = 'BB80C33D5E98E6D84FF51B7848334B0DD66B65917DD84CEDDC38CC189D654135' }
        @{ Path = 'powershell\ref\System.Formats.Tar.dll'; Sha256 = 'A50F43F407D84F142C6AE75EA5C16DCD67DF99FEC88D49D875FFECD0D334AE8B' }
        @{ Path = 'powershell\ref\System.Globalization.Calendars.dll'; Sha256 = 'BC55FC997EB8529610DE2F01D3C84DE00864670DE6CC7EEA8A565466869C76E2' }
        @{ Path = 'powershell\ref\System.Globalization.dll'; Sha256 = '243CD8DFB7C142B11A473FB2E0492CD179EF61EC13FE0BFC1DB0E15D7CE2349E' }
        @{ Path = 'powershell\ref\System.Globalization.Extensions.dll'; Sha256 = '899E4743AB3BF2EA8B1B02C0076299F71D694776BAD52C3DC9BBFB0DC338DABC' }
        @{ Path = 'powershell\ref\System.IO.Compression.Brotli.dll'; Sha256 = 'B93B7A4E7AA9BA2222447B386C02A0680974B06AB6C4B2746E58EAE92878D996' }
        @{ Path = 'powershell\ref\System.IO.Compression.dll'; Sha256 = '115BEABC97D504084EA26A39C828A939B5B942556F5B1F898D78A8492F22476D' }
        @{ Path = 'powershell\ref\System.IO.Compression.FileSystem.dll'; Sha256 = '2BFF05B0DD9D730B831433FD8416D8C5A91C368DAD6D26E70103D79869C2D5E0' }
        @{ Path = 'powershell\ref\System.IO.Compression.ZipFile.dll'; Sha256 = '0A86EDD15AEEF356A7434C0D21E7E1A3361892CD7EE7F40647F2FD2D93DBF1AE' }
        @{ Path = 'powershell\ref\System.IO.dll'; Sha256 = 'AD3A2F38494212BC09058CC7740797EEA3BD2B135E8F8294096D94C7CC6935C7' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.AccessControl.dll'; Sha256 = '1AAC8F949074DCC1C190FCB20C9A56509912D6A751CA298EFBA1F637DE5784F3' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.dll'; Sha256 = '21D8A316BAE5B143E638C5A01E09BD5FDA3ABDB2CC73836760D02D7B95D70946' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.DriveInfo.dll'; Sha256 = 'AFF719061C43DC65DB42BC42D4465D06C2D10B048BFD04F615CAB618B3547AA4' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.Primitives.dll'; Sha256 = '09377171C3A1E0C8880F542FCF53F7B40841B7FB5E4AA549C2A87287D8F3625D' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.Watcher.dll'; Sha256 = '75C7046107B7B4A9BCABA673C0605EA34A0A0AD32561A48C3DDF4DC01219A927' }
        @{ Path = 'powershell\ref\System.IO.IsolatedStorage.dll'; Sha256 = '2A5E4C9817A3FF2ECC46BE799ED49B2D24B535885F4C7152F44CB64C763CDC7E' }
        @{ Path = 'powershell\ref\System.IO.MemoryMappedFiles.dll'; Sha256 = 'A308BC13AAFE21DC41FDAF0FDDA8ECE508C15BDF4212516DB18DF55D035B9141' }
        @{ Path = 'powershell\ref\System.IO.Pipelines.dll'; Sha256 = 'F03DBD196B54C69052BF8D593811FDEEF9FB0D9AD2BF166DC1C1C0C642E60458' }
        @{ Path = 'powershell\ref\System.IO.Pipes.AccessControl.dll'; Sha256 = '1437CA712EE41A129A86E73144C150435979336C768EAFCC96D168A86C69D864' }
        @{ Path = 'powershell\ref\System.IO.Pipes.dll'; Sha256 = '482607AEA2CCDD1C469849468C73B7E1651B8CE5FAE064E55B219226A3E638AC' }
        @{ Path = 'powershell\ref\System.IO.UnmanagedMemoryStream.dll'; Sha256 = 'B11D5720B1C5FA8240678A68A9590F263AD5003F3893AED888F9690CD2CAF8C3' }
        @{ Path = 'powershell\ref\System.Linq.AsyncEnumerable.dll'; Sha256 = '03FC0AB92136A168D23C6DEC27C54946319DA18456EC9A3C0B4F6799F4767FF2' }
        @{ Path = 'powershell\ref\System.Linq.dll'; Sha256 = '8B89F8F51BB2E74C255D3CC729FA0329F364601EC749BDDF5DD3E68F75E67550' }
        @{ Path = 'powershell\ref\System.Linq.Expressions.dll'; Sha256 = '53A88D6B186789E69030B6B9C0EEFD666ADE5BA237A29808AD50A675B3752742' }
        @{ Path = 'powershell\ref\System.Linq.Parallel.dll'; Sha256 = '6B2EFAF13F7C59814E843B5075C8D3AD8AD5DC6105928113729F2ABBEA70BA0C' }
        @{ Path = 'powershell\ref\System.Linq.Queryable.dll'; Sha256 = 'EF4ED63509047CA0866BC491939F2D3D8D8F3E1F5E43FFB8DC66FDD13621D882' }
        @{ Path = 'powershell\ref\System.Memory.dll'; Sha256 = '5B970E732F0D82BFE807B40CBA847E7C8F51A15918B0E2E0EA176F4F14C9DEFC' }
        @{ Path = 'powershell\ref\System.Net.dll'; Sha256 = '6366776AD23F7BC1750A15A6DCA8E70ED25AAC6D5B46E0B7ADC977299B185F13' }
        @{ Path = 'powershell\ref\System.Net.Http.dll'; Sha256 = 'F6842EB014E4E8D032EB5C14AF5103D4A16A17BA759D6CEA6844B5537DB9C701' }
        @{ Path = 'powershell\ref\System.Net.Http.Json.dll'; Sha256 = 'D63B70C0CDDFDA9993EA5BB76F34D20CCA69C5F6F6541EDA2B1F3EDC75FDEC26' }
        @{ Path = 'powershell\ref\System.Net.HttpListener.dll'; Sha256 = 'CA3AA8C8CC4C1FECE3C5BA56FBC0FEBEAC6472C048679D79A858380D9C6E1CBA' }
        @{ Path = 'powershell\ref\System.Net.Mail.dll'; Sha256 = 'BE8C9480C04627AEFE3578438193D010720C6B640AD72FC9FA4BFDB43A9BA90C' }
        @{ Path = 'powershell\ref\System.Net.NameResolution.dll'; Sha256 = '4C80B4B2353F4400B8123580E750199299E5EAC1523A67311ED54592F7D4B520' }
        @{ Path = 'powershell\ref\System.Net.NetworkInformation.dll'; Sha256 = 'F679A87FD3CDFFF75E2622155E0F3F6C57C109710E5722A8D04BA91ADF9D001B' }
        @{ Path = 'powershell\ref\System.Net.Ping.dll'; Sha256 = 'A27713395B57EB2D4DD9A44284DCDFD1DDAEEA8771B7EE33D5E14C9C46B9F30E' }
        @{ Path = 'powershell\ref\System.Net.Primitives.dll'; Sha256 = '5C284E14FAFBD2DE8B2D7DEEBD7378B611D0C641947FD9A6F96F0046C082160E' }
        @{ Path = 'powershell\ref\System.Net.Quic.dll'; Sha256 = '9366FB1936B63148AEAE9290B496B07FDE772A24C66392C7B2D29900ED9E60CF' }
        @{ Path = 'powershell\ref\System.Net.Requests.dll'; Sha256 = 'B78EA97AC6911AB4736CA586AED4E2534C6BFD82DC401DD27FE2F20D8B98A10E' }
        @{ Path = 'powershell\ref\System.Net.Security.dll'; Sha256 = '44E178CFD5255FA77AFFA63437BA3F13C792F22650BD4403645E49F6C7030398' }
        @{ Path = 'powershell\ref\System.Net.ServerSentEvents.dll'; Sha256 = '512A76B2857E79A252453AFBD304E19B0D4F228AF688A139E8974A2D50932473' }
        @{ Path = 'powershell\ref\System.Net.ServicePoint.dll'; Sha256 = 'C9FA2B278D8CA122437E5297F1BBAC1C0F3D6F19CDD82A055453461C2214BA61' }
        @{ Path = 'powershell\ref\System.Net.Sockets.dll'; Sha256 = 'C159D1748173981FFDB74EB24434F614980AC26287FFE4C3A583AE5D997DDE8A' }
        @{ Path = 'powershell\ref\System.Net.WebClient.dll'; Sha256 = '9FFB3A2136046D17FE49CEE8B8551E94ACCEB143BA602169C62188AA0213F719' }
        @{ Path = 'powershell\ref\System.Net.WebHeaderCollection.dll'; Sha256 = 'EDD645C9248684F18F8D1E7B97FE32E37633E4B6E4DEB18A8A1AD946F2F96615' }
        @{ Path = 'powershell\ref\System.Net.WebProxy.dll'; Sha256 = 'BF1D660EBD8FD8BF83716C0A7EC51BD7B9091CC5B188B3E5236B02AF9EFD32F2' }
        @{ Path = 'powershell\ref\System.Net.WebSockets.Client.dll'; Sha256 = '219D24346BD72B3DB397C222B7BBA486C7FCAB5101CA2D085E9AC7EF20C22C92' }
        @{ Path = 'powershell\ref\System.Net.WebSockets.dll'; Sha256 = '64F022C0B8753EFAC8506FBBB13838AFCC1AB6CF2A53801A1ED4EAD6469F4B78' }
        @{ Path = 'powershell\ref\System.Numerics.dll'; Sha256 = 'CA2D9BDBEE55F721EA4EFE81D24C78C4B73BEAD9EE6592D74F558D632BD6EEDA' }
        @{ Path = 'powershell\ref\System.Numerics.Vectors.dll'; Sha256 = 'CB6D8FA534E23C7E80AE82B50193C62808407ED2B2777206900D9C3F4A3E8D4C' }
        @{ Path = 'powershell\ref\System.ObjectModel.dll'; Sha256 = 'CF5D6B67DD815BDACD5F5A055AC5D8051835698104B4BC7D1C66A5DB7E889CC6' }
        @{ Path = 'powershell\ref\System.Reflection.DispatchProxy.dll'; Sha256 = 'E6CCD16588A86A8B69CF1BFA7122AF768A57A5EEBE0564E6DA6BCFB933679B36' }
        @{ Path = 'powershell\ref\System.Reflection.dll'; Sha256 = '8D6B75C1570A9DEAA9E5D8EB3902E1B1D1698AB8A4566575F100914E5490607F' }
        @{ Path = 'powershell\ref\System.Reflection.Emit.dll'; Sha256 = '04618410E5605B5B9732015B532F545E00F36E9D2A2BFAF779DB0F044DD88312' }
        @{ Path = 'powershell\ref\System.Reflection.Emit.ILGeneration.dll'; Sha256 = 'EE0B072FD826894A3087D9E2E7DBCA4B0C6056D62DD4F88F53285C101343A2E8' }
        @{ Path = 'powershell\ref\System.Reflection.Emit.Lightweight.dll'; Sha256 = '45641CF685B43AB1174A0E8EF6EA8FDC81BB048435EDA430D379C783E3F8EECD' }
        @{ Path = 'powershell\ref\System.Reflection.Extensions.dll'; Sha256 = '4C7A8D20F513E3539E1FCD5079A9A1C0B59B4DC08635F8E7F1651C6BFD2BBEBB' }
        @{ Path = 'powershell\ref\System.Reflection.Metadata.dll'; Sha256 = 'DC11A0963A67A94D623DE57D14CE87AF00FF294618FB1385E63EDB465725451A' }
        @{ Path = 'powershell\ref\System.Reflection.Primitives.dll'; Sha256 = '5CA3D2B994CF69746882A28AAF0162BFB3CBCDF59036C99FFFE3ABFBA955CB42' }
        @{ Path = 'powershell\ref\System.Reflection.TypeExtensions.dll'; Sha256 = '2671B69D96092797817158561C1915E18018DD5953F98BBB459061AEEF3361EA' }
        @{ Path = 'powershell\ref\System.Resources.Reader.dll'; Sha256 = '1AA024D2C0BCF766DCBD975C98E0BBBDFE08B771AC9A193CEBB3E0DBDFB03E1A' }
        @{ Path = 'powershell\ref\System.Resources.ResourceManager.dll'; Sha256 = 'DDCB88FC825D25AC7553BFDECA82A765C1BB15B7FD4C603A025AAA0391D76812' }
        @{ Path = 'powershell\ref\System.Resources.Writer.dll'; Sha256 = '89EE0F68A6F821B7833B9A5EBD43956733BBE7BE1CF3976C6DB66C92AE881B9E' }
        @{ Path = 'powershell\ref\System.Runtime.CompilerServices.Unsafe.dll'; Sha256 = '91CB1EE6467223D046D6C77A2861C3538F89D21B1633232A4534C5278878E6A1' }
        @{ Path = 'powershell\ref\System.Runtime.CompilerServices.VisualC.dll'; Sha256 = 'C0F76BF91A25593B4CF92286549A9DA8C2A85FC04E0F8DE74765FA0D64D75945' }
        @{ Path = 'powershell\ref\System.Runtime.dll'; Sha256 = 'BF96254EA093D9A45B5CEF711BCB601BA885A0CB1B4B2E4E401D5F018E5CECA2' }
        @{ Path = 'powershell\ref\System.Runtime.Extensions.dll'; Sha256 = '76D6373E3E82BEDC687047264D2699E61BD15D199BA3A2456C5394927435979E' }
        @{ Path = 'powershell\ref\System.Runtime.Handles.dll'; Sha256 = '69F9F2DE7BE3094FF2ED1620CB279CFED67CB81527EEFBCC7E7DE9E741C35CE9' }
        @{ Path = 'powershell\ref\System.Runtime.InteropServices.dll'; Sha256 = 'CA2AB971C7E7E26DBA5F7DAC6956DBC450F3758D5BD5DA21A016027E6B75F766' }
        @{ Path = 'powershell\ref\System.Runtime.InteropServices.JavaScript.dll'; Sha256 = 'D522DBBAF2DC0023E44E8CB610A1C9966B818E8774ED673BB648A6D46CB59C74' }
        @{ Path = 'powershell\ref\System.Runtime.InteropServices.RuntimeInformation.dll'; Sha256 = 'C8AFBC1D13FFF9C61425DAC3020B740B7DCD9D67FBA3CF40FA8369E592F30975' }
        @{ Path = 'powershell\ref\System.Runtime.Intrinsics.dll'; Sha256 = '1C883B7180613421AF30FA19E0902B17CF18F5B5E11291F2739F3808904DD8C8' }
        @{ Path = 'powershell\ref\System.Runtime.Loader.dll'; Sha256 = '17D7D195ADFF3EB28094A9526A18B6585D298113325DBDF6BBE1EE8EEF6A4BD2' }
        @{ Path = 'powershell\ref\System.Runtime.Numerics.dll'; Sha256 = '55985CDD84D0BF8B20297C4EF74C8658F56CF71751B783C347DBF0B5374EB305' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.dll'; Sha256 = '2618F0A8123B885241D972AF31835A09B0E86338441E62F6EC2F7F29C8C9C27D' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Formatters.dll'; Sha256 = '28F68C87CA594FECAF5DC917DF38194CB53A1733997325307129A22F55EC0352' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Json.dll'; Sha256 = 'CF7192F6F8E59E9B51B4B483BAFCE1EFBE733A334649F0FF46D9DAF18E2E6F80' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Primitives.dll'; Sha256 = '175D5795D67ABAD2EEEAE1E742ED83D322E91AF5D95610659AD225CD18E07A4C' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Xml.dll'; Sha256 = '6CC7DDE2C20C418FA252D2B7AA896E1CDE6A98B216B7420F9C7B4E2C98D24B81' }
        @{ Path = 'powershell\ref\System.Security.AccessControl.dll'; Sha256 = 'F46A09BF3A38909417184DD9724C776EB5E0399D54198DA4BD1B7EDD95450844' }
        @{ Path = 'powershell\ref\System.Security.Claims.dll'; Sha256 = 'D0B1355BDA73496DBEABAB3FBB69BC26B714768B751DDA0A9CDBCC1B8BCA74C1' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Algorithms.dll'; Sha256 = '50349A9D371E6A0315F99A3B5124701FB9E998DF862BE00487098241D45362B9' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Cng.dll'; Sha256 = '16D31CD78F36F9960E26DFD72BA38DE2C4506947BF92F39A84B2F04FA92990E4' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Csp.dll'; Sha256 = 'DD008250D96F6A400C5B8FE099988ED1C30CAC610291ECB0B3F85226DD019124' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.dll'; Sha256 = '28D1FAA6DF22B480E9DF23FFD94DE279F4C88BFAC590C08FBBF8F011A4086D8B' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Encoding.dll'; Sha256 = 'ECA6D55DBA6438F4FCEF5530B36D974FD65FE27667341351F825916320C9984A' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.OpenSsl.dll'; Sha256 = 'E46B8D099D96B705F0A990F55EEBF880D155DFEF1F72F05506112078BD76BD4C' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Primitives.dll'; Sha256 = '6053093F24159BF8D7F722FDD765E8D3FFA186287807D1FE7FC6551ACDE9775E' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.X509Certificates.dll'; Sha256 = '8ECA6C9F174A8A36D76C96404DD03849B2F4C472BE6639DB7D1A3DC22DF607F8' }
        @{ Path = 'powershell\ref\System.Security.dll'; Sha256 = '1F4FC1434A815BD43EE3B0CBE2E3C242F1A1A72EBEBF729461E1C24461FC2803' }
        @{ Path = 'powershell\ref\System.Security.Principal.dll'; Sha256 = '4BDC8D4D0FA9A2CD03A82557CB541BD873FDE8A58DA1560EA942030E8348A117' }
        @{ Path = 'powershell\ref\System.Security.Principal.Windows.dll'; Sha256 = '2DEB61B4C80D17614D014F4AB87CDF6BE618F50FDEF80A9E7A6ACFC7161A200E' }
        @{ Path = 'powershell\ref\System.Security.SecureString.dll'; Sha256 = 'B2EABA90BE63EBE0F1694CECDE3980CE54BD5F96ABBCF30F7910DD8478116167' }
        @{ Path = 'powershell\ref\System.ServiceModel.Web.dll'; Sha256 = '81101A916C962ECB064C5AA411CD4DC5C6E9FAD14CF96161E86609E389A606E9' }
        @{ Path = 'powershell\ref\System.ServiceProcess.dll'; Sha256 = 'ABC5A4EF4E2F2971FEF4FCA35BBBFBC36FF4F61D2AB9E104CF8B20A39699F113' }
        @{ Path = 'powershell\ref\System.Text.Encoding.CodePages.dll'; Sha256 = 'DB2F96C4D9C327D101597A869FE1D5C4EA338B91D2178510A2E7B074050BCB39' }
        @{ Path = 'powershell\ref\System.Text.Encoding.dll'; Sha256 = 'BAB4C129D6A7B1E58B964D2B471836A38C52A05FFAA016E6F32F6A9403196632' }
        @{ Path = 'powershell\ref\System.Text.Encoding.Extensions.dll'; Sha256 = 'F108BABEB1EC54EC54722599ABABBB8662677A10B3C039C9F30AAA945837F4E5' }
        @{ Path = 'powershell\ref\System.Text.Encodings.Web.dll'; Sha256 = '2AE6E84141B0D3C32FE7D298F6CA5B91429A73F2AACCB1E225441DF3E3BA2914' }
        @{ Path = 'powershell\ref\System.Text.Json.dll'; Sha256 = 'BDAD90CEC56AC0715BE7FE37D345BFF241D20431658B9C3002EF92254D558C15' }
        @{ Path = 'powershell\ref\System.Text.RegularExpressions.dll'; Sha256 = '9E47BC1929BEA83003DEDD983AED70C0612E0EF04F300CAF27B688A824CBF512' }
        @{ Path = 'powershell\ref\System.Threading.AccessControl.dll'; Sha256 = 'B7B262C77CD9E64A4AA304E43F973851CA012FB67B0CD7C6D4318F4B9B9D572B' }
        @{ Path = 'powershell\ref\System.Threading.Channels.dll'; Sha256 = 'F829172B2FD6441E5FA269546ED68AC91A32BF43DE5F03BA49122D143DFBAAF1' }
        @{ Path = 'powershell\ref\System.Threading.dll'; Sha256 = '718AC59C4C2BD82A2731783F1D8E28550E24DE83D15366871DB6C03710D915F3' }
        @{ Path = 'powershell\ref\System.Threading.Overlapped.dll'; Sha256 = 'BC9F238AE376EED458C8F2B4CD44D2EAB15161ACC732A23740DDF079E48191D0' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.Dataflow.dll'; Sha256 = '24554BBE2E161CFC327EF6317CBC474327804A089B51826619FD5D298E71A9CF' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.dll'; Sha256 = 'D782470FC752689640CE1373C935C0F124EC930444E6035D0E73959C36BDEAB5' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.Extensions.dll'; Sha256 = 'DDE13122B873626F3F0DAC82F11F2ABAD8C09085F764B008CBF89B41B89631AE' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.Parallel.dll'; Sha256 = 'D25D98BD9DDC8D07211F5631CE5A2BBB99AA9967602ACC30DA088B783E4ED2AB' }
        @{ Path = 'powershell\ref\System.Threading.Thread.dll'; Sha256 = 'E664EDFE17DE120FA3130727738B2FD34907585CBDAD6D4BF9BDEFCC74884B44' }
        @{ Path = 'powershell\ref\System.Threading.ThreadPool.dll'; Sha256 = '4B2D11E0CBFDDDFEEAFB6DD93A026712EAA7ADB064912DA0F272D79D69998FCE' }
        @{ Path = 'powershell\ref\System.Threading.Timer.dll'; Sha256 = '6EBDA97D2C89299474C22DD6CA74BB2D4C4443D8FC1F7138FFB460184A607947' }
        @{ Path = 'powershell\ref\System.Transactions.dll'; Sha256 = 'E44503F81E81C97FAB7A089343A3E34FFA13BB6A2F6D139465D031C82730FAA0' }
        @{ Path = 'powershell\ref\System.Transactions.Local.dll'; Sha256 = 'F68CB8EF5D5FDED739D2BB390CF62FB0E5E69D5BA550529E59464BF36EEB7D29' }
        @{ Path = 'powershell\ref\System.ValueTuple.dll'; Sha256 = '71EA73973C89777A0A044DF5BA2ED6BEC82C04DAB80314AED1F799B1768FB5F9' }
        @{ Path = 'powershell\ref\System.Web.dll'; Sha256 = 'EBC56AE796FD3BD517F2E492C7CD14FA6397EA024108D0FF8B347C2BA5D7826B' }
        @{ Path = 'powershell\ref\System.Web.HttpUtility.dll'; Sha256 = 'F62AD880B8DCDB70B76010F57C363DAE576E6F8171666D71075AA8D6E3BD827E' }
        @{ Path = 'powershell\ref\System.Windows.dll'; Sha256 = '91620713D53ACE17D8E781E7AE548AFCA1AB7BC8818CC7E8FE9F3F50C6A15B2D' }
        @{ Path = 'powershell\ref\System.Xml.dll'; Sha256 = 'C151E2590A80788F96E70230956851719437E35D76F6ACF912F56DEB029E926B' }
        @{ Path = 'powershell\ref\System.Xml.Linq.dll'; Sha256 = 'A7D22F38C38F157B30BD98D126C07A110484A0E96B6F6BC4CC2BE4E4A22B9122' }
        @{ Path = 'powershell\ref\System.Xml.ReaderWriter.dll'; Sha256 = 'A35B8D1D718635954CE6450CF23E72ECAC7ACA4A3613DBBD5C6BA9569DD4AE6B' }
        @{ Path = 'powershell\ref\System.Xml.Serialization.dll'; Sha256 = '2F2A28503FB3E1FD96C1CE07D959317662B1DC7CC7552613E51DC340B343FB3E' }
        @{ Path = 'powershell\ref\System.Xml.XDocument.dll'; Sha256 = '8FFE5DCFA83846F545BEB9B4FF276FE636444943CF05E8241962BF17831D76BE' }
        @{ Path = 'powershell\ref\System.Xml.XmlDocument.dll'; Sha256 = '0F7011900E405220DAFA3B312DEC2BD6AC5C583B535F3C9BF61B0D7CF2D8DA1F' }
        @{ Path = 'powershell\ref\System.Xml.XmlSerializer.dll'; Sha256 = 'C7ACC2E79D5305E807B9CADFCD343106F315DC2D0283A563D7F2D5EC92797211' }
        @{ Path = 'powershell\ref\System.Xml.XPath.dll'; Sha256 = 'C932D875F54506526D084AE5746FA2800E2FDB7C787AA56526A93441510E9F59' }
        @{ Path = 'powershell\ref\System.Xml.XPath.XDocument.dll'; Sha256 = 'F94E19FD092DE3E2849D7826DE0B80949ABB70F7DD5D71D16DE878F3F30D0794' }
        @{ Path = 'powershell\ref\WindowsBase.dll'; Sha256 = '9575D13C0906D317EC6C924BC8EEBC1A6BA31B5CED58B9391EE08F7C55BD3C55' }
        @{ Path = 'powershell\RegisterManifest.ps1'; Sha256 = 'F4C9775884308349756024F80F7CB021AD7BC18EDEF864A0DA48B42132E80036' }
        @{ Path = 'powershell\Schemas\PSMaml\base.xsd'; Sha256 = 'B860EF30B01C57486A56948800E9B2DA116EC473CBECBB33FA9F71B8CEAB90AE' }
        @{ Path = 'powershell\Schemas\PSMaml\baseConditional.xsd'; Sha256 = 'D26D4EF29124B2F9107B167D73E611F649FB2021D30C48A8616C6CC96230DE81' }
        @{ Path = 'powershell\Schemas\PSMaml\block.xsd'; Sha256 = '9A8B3C184394711480C38D71DB4850659B87729DF9EAC5A2235BDCF37A2020CF' }
        @{ Path = 'powershell\Schemas\PSMaml\blockCommon.xsd'; Sha256 = '928717B190B014F271C09C2FFB7633C1E660B26F0ECBDD926662121914795789' }
        @{ Path = 'powershell\Schemas\PSMaml\blockSoftware.xsd'; Sha256 = '88AA3462598B7C394350F83EF366E5F83885C50A9C6966F02179228277358334' }
        @{ Path = 'powershell\Schemas\PSMaml\command.xsd'; Sha256 = 'A3DA7F8F2260A826CE253C33BDA8576246B4298794765EDC4F80A433357C6B87' }
        @{ Path = 'powershell\Schemas\PSMaml\conditionSet.xsd'; Sha256 = '506415CD77EDE25B33C3E28FB89012B282E90B5D01F266323A83FEA9625F8EAB' }
        @{ Path = 'powershell\Schemas\PSMaml\developer.xsd'; Sha256 = 'AB9A7DDB85084F331ED79CB34374509767D9A64C510B0264682D5E682DC59497' }
        @{ Path = 'powershell\Schemas\PSMaml\developerCommand.rld'; Sha256 = 'CD8A9A6B113DB5005F2A5C8321E52368411691B5F0C5EB90595E2A97B0FDEE89' }
        @{ Path = 'powershell\Schemas\PSMaml\developerCommand.xsd'; Sha256 = 'BBC9B2DD6D4473F09CE95A4E44B7F654A8D34A70197BEABACD1C9FF5233C3DEC' }
        @{ Path = 'powershell\Schemas\PSMaml\developerDscResource.xsd'; Sha256 = '7C22D9A1393062734E4923657C48D9117F6AC824D4E3F85EF88D8DE23F8C7BDF' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManaged.xsd'; Sha256 = '5585FD25ED4FA8D39B75E9A83082EAB1D305B00839E7BCF05A24530E3D91D6EA' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedClass.xsd'; Sha256 = '4CB1C23D86D22B4BCC5ACA98CD309C37F54A30358D673115D460FEEACB78DF9A' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedConstructor.xsd'; Sha256 = '0CA55A744AD968B537742ED37CD62852DF01CD96533D4E17874AD4F75271C8DC' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedDelegate.xsd'; Sha256 = '961DAA1C4B3513B83CF2E37FDB1361BE0D123E8B2CFE7F32510AD534FEA98E3D' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedEnumeration.xsd'; Sha256 = '3AB7329914D7A9A6D711A62405089E736CE714EE4DE72F3493222887A72FDD39' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedEvent.xsd'; Sha256 = '93EBD3AF5A078830839B10C9DB753CD445DC2D1A78A5449C90AC605E7FFC397C' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedField.xsd'; Sha256 = 'B17F73ADD6678C4BC259065ADD380A9070531BC24A66AF3C4CAD3CF3D811F3A5' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedInterface.xsd'; Sha256 = 'B851D8BE146F1F51E5857045C28726585CC96A29C5A5A57DFC86CF7C509D8234' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedMethod.xsd'; Sha256 = '36EB2BC76B2CDBFD908DF62E16CA915F7490CE75CF7BC386974EF89AA77B32FF' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedNamespace.xsd'; Sha256 = '68D68D8CEC8181C0C3046B419426EE1BD4D0371ABFDBF9A6789755B0F5764D91' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedOperator.xsd'; Sha256 = '053C18557BE353860222E14D7CE5E5844F5A746BA45347A9E08DA1D5A2B29F3B' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedOverload.xsd'; Sha256 = '7D2695D2F6AB6EB3C0BAB6125EEE415545C3EABE0923B1B37519F2D4A8B9251D' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedProperty.xsd'; Sha256 = '832A25485EAA9060868E9258AA1F93626804ED439EE2B43B2D74F9CB0DC438C4' }
        @{ Path = 'powershell\Schemas\PSMaml\developerManagedStructure.xsd'; Sha256 = 'B7D1F7DDBCFEF43BD171FD78D5A255089A97762AD67C116B6A6998815905901F' }
        @{ Path = 'powershell\Schemas\PSMaml\developerReference.xsd'; Sha256 = '42C585D48C418C7EB47CBA298A147923597B967E236997BB815301B57E31CB92' }
        @{ Path = 'powershell\Schemas\PSMaml\developerStructure.xsd'; Sha256 = 'D1C0E02BB7207095E49EFC216A574B596A82E97B88E686E1C7A9717362623C44' }
        @{ Path = 'powershell\Schemas\PSMaml\developerXaml.xsd'; Sha256 = '83ED2EE26CF6AB4C95A880F1424F7D5E09385B71239B84B3CFFB58288EEFF3B2' }
        @{ Path = 'powershell\Schemas\PSMaml\endUser.xsd'; Sha256 = '24CAEE5D0536ED81EB68D6FD836CF08849E056497B6064971A145397A04EB853' }
        @{ Path = 'powershell\Schemas\PSMaml\hierarchy.xsd'; Sha256 = 'D50D8096A11350A8E3B6873CF9CBC173B8A4322324B16F949538B1B98857C5B4' }
        @{ Path = 'powershell\Schemas\PSMaml\inline.xsd'; Sha256 = '5A1A2D4586203BB3D6A4E6EC93E4D09D0AB66D33539B88A2550A36100D1E16FD' }
        @{ Path = 'powershell\Schemas\PSMaml\inlineCommon.xsd'; Sha256 = '02071402B963966AD574AB09BB42719BDB1CE6CD7E9AF260A13FAF9EBB580C55' }
        @{ Path = 'powershell\Schemas\PSMaml\inlineSoftware.xsd'; Sha256 = 'C444CD1121A8B83B0FFE5A8467CC10D2D810C5A7765F4B4406D1EB329CD8901D' }
        @{ Path = 'powershell\Schemas\PSMaml\inlineUi.xsd'; Sha256 = 'E7FF025576E482632878709E208B95916CCDCA2AF108C1C7B9218FB8472C1AE3' }
        @{ Path = 'powershell\Schemas\PSMaml\ITPro.xsd'; Sha256 = '767328AD7B14EC90731E52D04EF27873EA674D34DD30297CB0FBA2A11242E96E' }
        @{ Path = 'powershell\Schemas\PSMaml\Maml_HTML_Style.xsl'; Sha256 = '99E1AD569C30396EFC7F37ACD08A8F0F41B20FF82E513D738E331C0EAC5DDC1C' }
        @{ Path = 'powershell\Schemas\PSMaml\Maml_HTML.xsl'; Sha256 = 'BDA0F195C928E6C18E226A83C77A1477DD88B70025D78F12D92605BBD10723BB' }
        @{ Path = 'powershell\Schemas\PSMaml\Maml.rld'; Sha256 = 'A711A691FDFDBEEEF09CB23543A8AC3D6BBF92AABEEC05939FCA51665229E710' }
        @{ Path = 'powershell\Schemas\PSMaml\Maml.tbr'; Sha256 = '0FFD2E7097B51E0C6E1C1A18867658312D39AC68D8179049521F9ECAEB2CBF08' }
        @{ Path = 'powershell\Schemas\PSMaml\Maml.xsd'; Sha256 = 'FDA94A92FE41A7280D7F5ECE13CFC0042D4E1049E8FF961717628412317F6AE2' }
        @{ Path = 'powershell\Schemas\PSMaml\Maml.xsx'; Sha256 = '639E5ED55BB9FD20672C74C20020C6C96B5FF721E45E9A337133AF858998B08C' }
        @{ Path = 'powershell\Schemas\PSMaml\ManagedDeveloper.xsd'; Sha256 = '3B89CB9A72549C46A56D9EA2EA12AC53CBC7DDD3392012FDD9D69EF261961AD2' }
        @{ Path = 'powershell\Schemas\PSMaml\ManagedDeveloperStructure.xsd'; Sha256 = '0FA8EACF615F4A726F846D2938E18E84BB641BB28579BD9E2AB83F3D46D505FA' }
        @{ Path = 'powershell\Schemas\PSMaml\ProviderHelp.xsd'; Sha256 = '0E6ADBE5B896F075BF55AE6F2C1966E0E5596F79BC282C2D17CC36CCF41C30CF' }
        @{ Path = 'powershell\Schemas\PSMaml\shellExecute.xsd'; Sha256 = '52F48B0830346E30C782AA5C379DC547D0F40265FF1504276C904B819446409E' }
        @{ Path = 'powershell\Schemas\PSMaml\structure.xsd'; Sha256 = 'F35E24830E9E1A6AC79DEDFBC3F2EF03EFF8D41EF8C2414E8BA1C1A52E527391' }
        @{ Path = 'powershell\Schemas\PSMaml\structureGlossary.xsd'; Sha256 = '4425E365BA3B646B11E5625644D5F98B0151F60ED2BA0A28316570D7D68F6FA5' }
        @{ Path = 'powershell\Schemas\PSMaml\structureList.xsd'; Sha256 = '176D55D7715DDECCCBE51330E9C012E09972AE3E4A9C9AC8D1C5869B9510540A' }
        @{ Path = 'powershell\Schemas\PSMaml\structureProcedure.xsd'; Sha256 = 'D323AEB14F98A01583E538DD92EF445E1094DB861DC7205D5D2062976DE539B3' }
        @{ Path = 'powershell\Schemas\PSMaml\structureTable.xsd'; Sha256 = '63D397B018E5D3783AE3057658D7ADCB44F968BFD81329D2FCEA1ABB91F2C7B8' }
        @{ Path = 'powershell\Schemas\PSMaml\structureTaskExecution.xsd'; Sha256 = 'C37308C8CDB9AC988C94A850A848FC79707FB5D268F7E17072D6D2FB8E83E852' }
        @{ Path = 'powershell\Schemas\PSMaml\task.xsd'; Sha256 = '808A13CEEEBDA94C0152B93A52A7825E20B5C01780A3EC6C2AE0C8AC0230ED74' }
        @{ Path = 'powershell\Schemas\PSMaml\troubleshooting.xsd'; Sha256 = 'FBA82FDA979C33074968ED01AD95970FCF1151F3E7C298955BD501D5CA554633' }
        @{ Path = 'powershell\sni.dll'; Sha256 = '68705C4EF9AB818F2956A78E05F3FEFCE501A1448793B073B46110BEB49B47D6' }
        @{ Path = 'powershell\System.AppContext.dll'; Sha256 = 'A162B28950F206E8DC702937F1E6127A27EB9DFB2E86C4F95AA790241832BE61' }
        @{ Path = 'powershell\System.Buffers.dll'; Sha256 = '70D102A7B0DE1E60B9E2662DDD323BD7DEA78DDE60A0CCFAB75204F0DF9A1795' }
        @{ Path = 'powershell\System.CodeDom.dll'; Sha256 = '9667C25D0BB9D1945C72284E91BD5286566C523724E5B2ABB8A727278E65E9CD' }
        @{ Path = 'powershell\System.Collections.Concurrent.dll'; Sha256 = 'B069581132C576BC71B62FD084B85C04D330507ADE7F17119C39036F8D96E9D3' }
        @{ Path = 'powershell\System.Collections.dll'; Sha256 = 'CDC4ED6015E66E404A99F93BEB6CF39E85149FF75CB464A7AE056BE2DC986F3A' }
        @{ Path = 'powershell\System.Collections.Immutable.dll'; Sha256 = '01B56B4E8B909C0A7D21254B3869D419A10D47F8C1BC5B0F05A85D486B437B8D' }
        @{ Path = 'powershell\System.Collections.NonGeneric.dll'; Sha256 = '96F06A19E2A46E181E6755A54730994B8CE71CF6CCB87F57F0BC9C46C47C8399' }
        @{ Path = 'powershell\System.Collections.Specialized.dll'; Sha256 = 'EAE9D4DAF0FD1BF488C865A93C0F0E88A858EFE488F07FDE13A3B72133BF344B' }
        @{ Path = 'powershell\System.ComponentModel.Annotations.dll'; Sha256 = '74763E501F2EFDED7DA2FC9E3BF64572E30A37D1EB3B777C13FEE2EF704A4D69' }
        @{ Path = 'powershell\System.ComponentModel.Composition.dll'; Sha256 = '1799469A640911C747C6827E59684B9C8F199D1799EEC1C3071BC5250736EFC1' }
        @{ Path = 'powershell\System.ComponentModel.Composition.Registration.dll'; Sha256 = 'B3F80F7ECE5ADF2728832EA4A24D6A993800F3359F5944084F1167105F038615' }
        @{ Path = 'powershell\System.ComponentModel.DataAnnotations.dll'; Sha256 = 'DD1DA6F192F8B09351962B0575B30A5F62C871EFFA8441E21210D309A30413A3' }
        @{ Path = 'powershell\System.ComponentModel.dll'; Sha256 = '19276A8A5656D824426653A7CCA87B99F0E844FAB5620D465C7B6E86FC99623F' }
        @{ Path = 'powershell\System.ComponentModel.EventBasedAsync.dll'; Sha256 = 'B5E3F1D92F533BCA3B03137D73092ED6203A254D7CBBCC39097CA2502E354913' }
        @{ Path = 'powershell\System.ComponentModel.Primitives.dll'; Sha256 = 'D673709F945F389EE67979476FAECF8196A1A1C938D9B7A8A77F0CB363C6EEB5' }
        @{ Path = 'powershell\System.ComponentModel.TypeConverter.dll'; Sha256 = '4CAFE70B609CB20AA6866219DB6DACEE48213F4EF21F9757510893EC4BAB96C5' }
        @{ Path = 'powershell\System.Configuration.ConfigurationManager.dll'; Sha256 = '593F02027D390212EA99DEA5C597957BE90ADE59E1ADFE378186584125C607FA' }
        @{ Path = 'powershell\System.Configuration.dll'; Sha256 = '63BDDE2180B300CA52B3CAB444AFE1A191BEA028F58D75454CE4BFAEE7670421' }
        @{ Path = 'powershell\System.Console.dll'; Sha256 = '91BC2ECEFFA9314F0BC4F330CB02269CEC37C500D9A662729FA9BFEBF83538B4' }
        @{ Path = 'powershell\System.Core.dll'; Sha256 = 'F681FB3654B84937430BC6D21B731379A497DA1A381136D2339F11141FA05E09' }
        @{ Path = 'powershell\System.Data.Common.dll'; Sha256 = 'C02AC52850E19B38FC33F5F86B77A5D90DFCF786B83F84722ACE9050097ACD4E' }
        @{ Path = 'powershell\System.Data.DataSetExtensions.dll'; Sha256 = '135723731E29068C1236C1157BD84229E62D569261D5664FAB460541CC2C9C17' }
        @{ Path = 'powershell\System.Data.dll'; Sha256 = '8B8D86E939DC16C1FC477BBBCAABF6D0C8F3843721077B3D59B2FFC30816AFE7' }
        @{ Path = 'powershell\System.Data.Odbc.dll'; Sha256 = 'D9DC216BC354F6109F2CC69F8726C92C3C3422B3F69FB8B58382C7D8E52BE005' }
        @{ Path = 'powershell\System.Data.OleDb.dll'; Sha256 = '3F6B0BD6F1D9C36D48C6E791CDDB0FC0C438024E44B56276A5688D086E836D9E' }
        @{ Path = 'powershell\System.Data.SqlClient.dll'; Sha256 = '2A7E2C7ED752E4DBC26FE2A8C552A5B2D6A2A05874EFF5FB83C7CE582172B6D1' }
        @{ Path = 'powershell\System.Design.dll'; Sha256 = 'C110ACF1ADF021C6614D652EF213408AE7834FA43C4F44B2D1F6F6764CC91905' }
        @{ Path = 'powershell\System.Diagnostics.Contracts.dll'; Sha256 = '99A21E83228004FC74D26504CC4F30DB9C57042FCA43E730884BB479408C9516' }
        @{ Path = 'powershell\System.Diagnostics.Debug.dll'; Sha256 = '50884308A5D2BD87EFC64A57446376E60CA894FAA16B59E723EC3FE222D0434E' }
        @{ Path = 'powershell\System.Diagnostics.DiagnosticSource.dll'; Sha256 = 'EE92F1A28D027330D867E1EA4AF1BE2D323C4CE02D4AF8A9607372EFC45D9044' }
        @{ Path = 'powershell\System.Diagnostics.EventLog.dll'; Sha256 = '0265DCD96CA309F37EAD012B820302719B66B511E10E71A5B88135343A76AFCD' }
        @{ Path = 'powershell\System.Diagnostics.EventLog.Messages.dll'; Sha256 = 'D7E364045CB5534A4496EA6D6D51CD462B34162B1CF3AA1ACA1DE729E066E458' }
        @{ Path = 'powershell\System.Diagnostics.FileVersionInfo.dll'; Sha256 = '56E63E8947163463ADF0D068AEB323B0419E05C43C517E22B8193519466603B2' }
        @{ Path = 'powershell\System.Diagnostics.PerformanceCounter.dll'; Sha256 = 'A94D6E61204FE56C908C1706C410CAFFC6B25678165B7C39B2EE61175B10B743' }
        @{ Path = 'powershell\System.Diagnostics.Process.dll'; Sha256 = '3F1EFEB69D403562D0B62EF6DFF90817B20A5F4E826FDD4E4E97926B10DBE2E9' }
        @{ Path = 'powershell\System.Diagnostics.StackTrace.dll'; Sha256 = '0218CC2692970F5DA3C15969A89B72605E5A22CDEF2F130D26C77B2BB03DFB44' }
        @{ Path = 'powershell\System.Diagnostics.TextWriterTraceListener.dll'; Sha256 = '56DB6A5263A1331DB4C9DF0824EC6794C42CBC187B14C9F24F91D318FC189AAD' }
        @{ Path = 'powershell\System.Diagnostics.Tools.dll'; Sha256 = '04965D02AC79875E2CB527C7664E022D2CA2E848097FE07C94C165FDC76D6034' }
        @{ Path = 'powershell\System.Diagnostics.TraceSource.dll'; Sha256 = '0468EDAC9333524BB54CF3EDF39CCB83BFBE4DFEB78A1A96B9D8B2AAA363BF8C' }
        @{ Path = 'powershell\System.Diagnostics.Tracing.dll'; Sha256 = 'D3A018A537465E30E76541EE90D0027FC6494197228354B46A3B22162626C266' }
        @{ Path = 'powershell\System.DirectoryServices.AccountManagement.dll'; Sha256 = 'BD074B00423DE86B8E2172EF2355CEE5B0821E21A09FE7CF391D50FC3BA98C01' }
        @{ Path = 'powershell\System.DirectoryServices.dll'; Sha256 = '4F36940BE8B298AEF2C58DD203B067ECFEB926968534C55330153958AD36FFCB' }
        @{ Path = 'powershell\System.DirectoryServices.Protocols.dll'; Sha256 = 'CB09C4D7614BFE63B326036FE7FFC584C82D0D64DE81FB2CAF04BAEEC4CF0194' }
        @{ Path = 'powershell\System.dll'; Sha256 = '773398B8589CADA796321DA31847DD96B43C1BB6E6BDE4BE6336D4B92350E760' }
        @{ Path = 'powershell\System.Drawing.Common.dll'; Sha256 = '74D573B6DA16D279DA446ECFB2AE1AAF93B5F2EFBE85DC3D5AE6E3A2C9825506' }
        @{ Path = 'powershell\System.Drawing.Design.dll'; Sha256 = 'B0CD02A9C5673CDD5BBC70CFF0DBB18D8145C5F257C2F6F9AC107915C1F79859' }
        @{ Path = 'powershell\System.Drawing.dll'; Sha256 = '0CD54BD16B0C898CFC215222F27594BF1DCA6A1A138FF26BA57F74B52FBBA03B' }
        @{ Path = 'powershell\System.Drawing.Primitives.dll'; Sha256 = 'BE4F489F37CFA56B9E1D6E68D7F7E50AAEF02F78BD2BE678A1D25573CA1DC4C6' }
        @{ Path = 'powershell\System.Dynamic.Runtime.dll'; Sha256 = '58473493C44979B2523E636245FEA309540D27CE1F22F172B0E4E3142D95A0F9' }
        @{ Path = 'powershell\System.Formats.Asn1.dll'; Sha256 = '58366EE4102C89BBBE3A3BD2397492B2191C6AC1E8FC1628EB60978913B67D02' }
        @{ Path = 'powershell\System.Formats.Nrbf.dll'; Sha256 = '40B13AF1C6184FABD1B98F16D89BD3F71400DB68D18520A8D1E72E205C19381C' }
        @{ Path = 'powershell\System.Formats.Tar.dll'; Sha256 = 'C298052CB862C37BF598A41A1EE109783FEDA6B7C4C64622D017D598ED2B3B9C' }
        @{ Path = 'powershell\System.Globalization.Calendars.dll'; Sha256 = 'BC55FC997EB8529610DE2F01D3C84DE00864670DE6CC7EEA8A565466869C76E2' }
        @{ Path = 'powershell\System.Globalization.dll'; Sha256 = '243CD8DFB7C142B11A473FB2E0492CD179EF61EC13FE0BFC1DB0E15D7CE2349E' }
        @{ Path = 'powershell\System.Globalization.Extensions.dll'; Sha256 = '899E4743AB3BF2EA8B1B02C0076299F71D694776BAD52C3DC9BBFB0DC338DABC' }
        @{ Path = 'powershell\System.IO.Compression.Brotli.dll'; Sha256 = '57C82278C25454D1668713C8FF1DB0B584A786535271CC212FEB6EB069FAD696' }
        @{ Path = 'powershell\System.IO.Compression.dll'; Sha256 = '7F7CD3A7B2C7B7EA4C92657BBDC046A015FE8B2C3D29869F94DBBB11F9054253' }
        @{ Path = 'powershell\System.IO.Compression.FileSystem.dll'; Sha256 = '2BFF05B0DD9D730B831433FD8416D8C5A91C368DAD6D26E70103D79869C2D5E0' }
        @{ Path = 'powershell\System.IO.Compression.Native.dll'; Sha256 = 'FFAB5A7F154ABA8A57FCC477A645F9A65F010CF305403BACDBBAA31C8665093B' }
        @{ Path = 'powershell\System.IO.Compression.ZipFile.dll'; Sha256 = '055ECA584BF6FDC0C97982B5509391A0711F3DF3B2FC7A2CE48B12D00467FB71' }
        @{ Path = 'powershell\System.IO.dll'; Sha256 = 'AD3A2F38494212BC09058CC7740797EEA3BD2B135E8F8294096D94C7CC6935C7' }
        @{ Path = 'powershell\System.IO.FileSystem.AccessControl.dll'; Sha256 = '8FB94036EA50436490232BC038FA6CA026B1EA3C1C64AFD71D80195EDBA6E41F' }
        @{ Path = 'powershell\System.IO.FileSystem.dll'; Sha256 = '21D8A316BAE5B143E638C5A01E09BD5FDA3ABDB2CC73836760D02D7B95D70946' }
        @{ Path = 'powershell\System.IO.FileSystem.DriveInfo.dll'; Sha256 = '403A519685EE5B8607BB36D06BA95884471351990C4821634CCBE22D1FEE574B' }
        @{ Path = 'powershell\System.IO.FileSystem.Primitives.dll'; Sha256 = '09377171C3A1E0C8880F542FCF53F7B40841B7FB5E4AA549C2A87287D8F3625D' }
        @{ Path = 'powershell\System.IO.FileSystem.Watcher.dll'; Sha256 = 'C5C8C7D667457189620E74717B1BA3867A39576053BE0BB04D035E458195E37C' }
        @{ Path = 'powershell\System.IO.IsolatedStorage.dll'; Sha256 = 'D7B75E694BFA1F2C23FE79BD829F3097405B80D6A6DB6A54A890DB239CAD2DFC' }
        @{ Path = 'powershell\System.IO.MemoryMappedFiles.dll'; Sha256 = 'C3355EC00006B1F843A09EE066D8E42D9105CD6F8291BF0763179864FBE0CEFE' }
        @{ Path = 'powershell\System.IO.Packaging.dll'; Sha256 = '0CFD7968E6257C89F4928A80C86FE18C01DEC460E89F62D134A63FCE8E7C2853' }
        @{ Path = 'powershell\System.IO.Pipelines.dll'; Sha256 = '989733EECB2250CED1BB53F687BBFBAEE342699D16109183C821C9B029527FA4' }
        @{ Path = 'powershell\System.IO.Pipes.AccessControl.dll'; Sha256 = 'BD767F7FC03374426C397DCCB0E1CEEC1D69481FC64D8AA3EDDC363738BDFE52' }
        @{ Path = 'powershell\System.IO.Pipes.dll'; Sha256 = 'E15C04B8374CD06FDCFD655E46C00852B44FBF4EF40223D61C4ED89DF926C508' }
        @{ Path = 'powershell\System.IO.Ports.dll'; Sha256 = 'B966DED7A134701DC6987D927FE21BFC0B80FF42D9A4B609BB5BA3FD17DCA0D4' }
        @{ Path = 'powershell\System.IO.UnmanagedMemoryStream.dll'; Sha256 = 'B11D5720B1C5FA8240678A68A9590F263AD5003F3893AED888F9690CD2CAF8C3' }
        @{ Path = 'powershell\System.Linq.AsyncEnumerable.dll'; Sha256 = '1CEC273B59FD4A6AB7ACB7D75ECE37C43EC8B7E4393C972BCDA0939EB617E615' }
        @{ Path = 'powershell\System.Linq.dll'; Sha256 = '4C4A13A19823AEE4D84F03D933EF9F956E389A1538C5D9E9E22E47AA50E7311F' }
        @{ Path = 'powershell\System.Linq.Expressions.dll'; Sha256 = '5F0533AD9139CD65DB4D31C544A1F8874773AD54F688592CF0CDA3888FB0326A' }
        @{ Path = 'powershell\System.Linq.Parallel.dll'; Sha256 = 'F21DB1EDDBC115B18EEBF4D3C7A6955A0C467838A4911AB4711709ECEF31312D' }
        @{ Path = 'powershell\System.Linq.Queryable.dll'; Sha256 = 'CD4E9E61346B6713AB58C9FABD3C86AC52E6BD4A22213FD1879D7A8EE4D65B23' }
        @{ Path = 'powershell\System.Management.Automation.dll'; Sha256 = 'E665BEFCF76B98296FA4A35E6D97E3A19D63123DD7033F8CFD0B9C2EC250FE93' }
        @{ Path = 'powershell\System.Management.dll'; Sha256 = '7855041BDAEA87F284329F8D03BEA23E17EB45A1463E0512DA9C4CAFADAAC5EA' }
        @{ Path = 'powershell\System.Memory.dll'; Sha256 = 'A564392BAD4F4E13A7021C4B6BB95092A35C39FABCF4B3596DF485FFB1072551' }
        @{ Path = 'powershell\System.Net.dll'; Sha256 = '6366776AD23F7BC1750A15A6DCA8E70ED25AAC6D5B46E0B7ADC977299B185F13' }
        @{ Path = 'powershell\System.Net.Http.dll'; Sha256 = '12BF5479C7F43B7EEECF93EE5C62F18346533A8BC8DEE3986C6469776085B080' }
        @{ Path = 'powershell\System.Net.Http.Json.dll'; Sha256 = '17B20880FCBD3C573F31122C82A6801ED4BD6E0C0EC8986D09C73DCDE8007CD6' }
        @{ Path = 'powershell\System.Net.Http.WinHttpHandler.dll'; Sha256 = '3D1C9BF91DCFC3B9645758C4BCAD7033161C3B0EC96D259C7DBA3ADB9917120A' }
        @{ Path = 'powershell\System.Net.HttpListener.dll'; Sha256 = '99B85D040DDFE4A015E86FEC57D1770FF10F2517EE127F4A9E3EBE9ABF2CA6BB' }
        @{ Path = 'powershell\System.Net.Mail.dll'; Sha256 = '67FA30664338555F44CBA53BD01EE0C903ACDA3CC84C48232A3526A918F09A0C' }
        @{ Path = 'powershell\System.Net.NameResolution.dll'; Sha256 = 'DAF0BAA6731045986BC037C96A053AF575F73F047A30927F2146B193BC192737' }
        @{ Path = 'powershell\System.Net.NetworkInformation.dll'; Sha256 = 'C00C87464ECD1EE0AFC071C67342AC99D9FEC3AB0EC805AEB7B04044E672AE98' }
        @{ Path = 'powershell\System.Net.Ping.dll'; Sha256 = '16A5A2E908C917C8743EE0BEE14E3C6C8D8E0D525DAE877DDF90A18B03CC7D3F' }
        @{ Path = 'powershell\System.Net.Primitives.dll'; Sha256 = 'B711BC5298F35BB32DEC9D2DFE9682676D00C3396105373D3BFA7B1848C89E49' }
        @{ Path = 'powershell\System.Net.Quic.dll'; Sha256 = '3AF3AAF11845A00EADD16D7DFD167B4859D124BBBFAD97F3AB8526D89344E6EC' }
        @{ Path = 'powershell\System.Net.Requests.dll'; Sha256 = '0C52F0E63CA6FDB1C68EC116C2613E02D1A783598BD6A7CA352C90AE7FC610DC' }
        @{ Path = 'powershell\System.Net.Security.dll'; Sha256 = '73FB5754FE2D36999EC485A780B5C512C95818BB46432C1E7E82D3BD76B8AC6B' }
        @{ Path = 'powershell\System.Net.ServerSentEvents.dll'; Sha256 = '421E07485E39F98E18B546022EBD3AFD5BE346997A4AAD9F446A1DD5AFD48DD7' }
        @{ Path = 'powershell\System.Net.ServicePoint.dll'; Sha256 = 'C9FA2B278D8CA122437E5297F1BBAC1C0F3D6F19CDD82A055453461C2214BA61' }
        @{ Path = 'powershell\System.Net.Sockets.dll'; Sha256 = '8857AAE229431A35CB3B4EB4767B5ACDE08867A41BF6A4DC5ABBF1FDC64D4CB0' }
        @{ Path = 'powershell\System.Net.WebClient.dll'; Sha256 = '08238F9E5261796DDC43415386A8ADC362FDEFAF407EEA073BC15A51EA55BDF8' }
        @{ Path = 'powershell\System.Net.WebHeaderCollection.dll'; Sha256 = 'E6FEE3A4991244F17EC7FFA06AC0179CE0170E00A6D6FCCA86FB5F30ADD14E63' }
        @{ Path = 'powershell\System.Net.WebProxy.dll'; Sha256 = '80DDC6AEAB5BD2B7AB28E2FA6DA66ADC2C9407B70A8338EBAA5E71C38714BB47' }
        @{ Path = 'powershell\System.Net.WebSockets.Client.dll'; Sha256 = '591D63E223D0AE0B3A3197D0A9DC565EA59386FD8126D0B9843BBD2E1A482FF6' }
        @{ Path = 'powershell\System.Net.WebSockets.dll'; Sha256 = '10927AC2924DFB2E0D6C14CFBBF1AF73B6EF3302632BDE8ECCE08A556EBC1757' }
        @{ Path = 'powershell\System.Numerics.dll'; Sha256 = 'CA2D9BDBEE55F721EA4EFE81D24C78C4B73BEAD9EE6592D74F558D632BD6EEDA' }
        @{ Path = 'powershell\System.Numerics.Vectors.dll'; Sha256 = 'AA59B9E09FF99E5E84EC95D19EF2B251F1FA590CA72163C19CDC164679EA0E43' }
        @{ Path = 'powershell\System.ObjectModel.dll'; Sha256 = 'C952F387C151812C8EDBE2110F7766A0CC4B8F3ACE5264EE0408DA4F8BCDF6B0' }
        @{ Path = 'powershell\System.Printing.dll'; Sha256 = '76D5F68E15DA7236E75167538BECA23B172AB1A16E9E67C3B4F7ECAD57BFA81C' }
        @{ Path = 'powershell\System.Private.CoreLib.dll'; Sha256 = '7A814FEC49FEBC8AB284BFEBC59C4CC4BD0CDDA9786099012937B86944A99D44' }
        @{ Path = 'powershell\System.Private.DataContractSerialization.dll'; Sha256 = '707DD85E28AE56BAC37FE1D4F0B255EFFD30D7D3DE5545027C874E3F19FCA834' }
        @{ Path = 'powershell\System.Private.Uri.dll'; Sha256 = '3D8B31002049B2874CD2E2C65EF868A6E293946B0A0CEA5693950412134CF7CC' }
        @{ Path = 'powershell\System.Private.Windows.Core.dll'; Sha256 = '83BD88BC6963F6F73A382B27C8B91C15F4B29A8AF94936CF49BDE8152FB0359F' }
        @{ Path = 'powershell\System.Private.Windows.GdiPlus.dll'; Sha256 = '0593AC0DFD83D713CC823E0D02F3A5E530A2B2FFDA2BD0599E675B7761BF4365' }
        @{ Path = 'powershell\System.Private.Xml.dll'; Sha256 = '3DD0122D0661E7319521E752C7AF735EA0E6B8D30B34F2CAF641FD54D1594E0C' }
        @{ Path = 'powershell\System.Private.Xml.Linq.dll'; Sha256 = '6C6A97A07CFA4E2D0882E1D73C9BFC36E3FC2A7EF1F7372B61600D04850E4163' }
        @{ Path = 'powershell\System.Reflection.Context.dll'; Sha256 = '8E17F2F76E7430428511BECCCB006E65F56C22119CDC4417FA039EE81D1D4334' }
        @{ Path = 'powershell\System.Reflection.DispatchProxy.dll'; Sha256 = 'D905DE9D9395533CD8D7C0C721FB68DA10EE9438CD51BFBE5186DCB611540565' }
        @{ Path = 'powershell\System.Reflection.dll'; Sha256 = '8D6B75C1570A9DEAA9E5D8EB3902E1B1D1698AB8A4566575F100914E5490607F' }
        @{ Path = 'powershell\System.Reflection.Emit.dll'; Sha256 = 'CF14DF7EDAE65A2912BD1584F8450E3597AF89F893313083DA700922049C963C' }
        @{ Path = 'powershell\System.Reflection.Emit.ILGeneration.dll'; Sha256 = '7A944E43C3953CC7438DCEB96F875352AE2CC16E4F65F7D8297C5CC9D7E7E3C9' }
        @{ Path = 'powershell\System.Reflection.Emit.Lightweight.dll'; Sha256 = '17EB94E4DB4B520DA0C114A1C60E4B52FEEC10D1F33D0BFE33C3886F3788921E' }
        @{ Path = 'powershell\System.Reflection.Extensions.dll'; Sha256 = '4C7A8D20F513E3539E1FCD5079A9A1C0B59B4DC08635F8E7F1651C6BFD2BBEBB' }
        @{ Path = 'powershell\System.Reflection.Metadata.dll'; Sha256 = 'B317AB56F4EA4070B6EBDA0FF01911DB2303D9E731D494CF6D84B44729BF0D4C' }
        @{ Path = 'powershell\System.Reflection.Primitives.dll'; Sha256 = '5D60E7759BB68E637AD02834FED241D95A2F7B85B7E2B0897E99F08584650755' }
        @{ Path = 'powershell\System.Reflection.TypeExtensions.dll'; Sha256 = '4C7A2C01541EF78C7049ACAAC6D565E973DF249F6BE552E179FB950541BE87FF' }
        @{ Path = 'powershell\System.Resources.Extensions.dll'; Sha256 = '47E9C856218A9D77BD5539EBCFE95909BEF79A4715EEABEF52B27DE3D49DDAAB' }
        @{ Path = 'powershell\System.Resources.Reader.dll'; Sha256 = '1AA024D2C0BCF766DCBD975C98E0BBBDFE08B771AC9A193CEBB3E0DBDFB03E1A' }
        @{ Path = 'powershell\System.Resources.ResourceManager.dll'; Sha256 = 'DDCB88FC825D25AC7553BFDECA82A765C1BB15B7FD4C603A025AAA0391D76812' }
        @{ Path = 'powershell\System.Resources.Writer.dll'; Sha256 = '240B10E61BCDF51597C7ADB516623E6E134DFDE9F48AFC282DA55D6CA784D4C4' }
        @{ Path = 'powershell\System.Runtime.Caching.dll'; Sha256 = '044A31C9F37EC527D402F131A7052398B8941DFE08CEFA41C952DA9DB7D6FACB' }
        @{ Path = 'powershell\System.Runtime.CompilerServices.Unsafe.dll'; Sha256 = '91CB1EE6467223D046D6C77A2861C3538F89D21B1633232A4534C5278878E6A1' }
        @{ Path = 'powershell\System.Runtime.CompilerServices.VisualC.dll'; Sha256 = 'F14E1287E26C66E44ACA2054F76121EF4C00EEB3EF981901CF6E71DEA1CC9E58' }
        @{ Path = 'powershell\System.Runtime.dll'; Sha256 = '85702AAC1444816197306F0D3F1919B404016BD4298B25E3E823270390DA36B5' }
        @{ Path = 'powershell\System.Runtime.Extensions.dll'; Sha256 = '76D6373E3E82BEDC687047264D2699E61BD15D199BA3A2456C5394927435979E' }
        @{ Path = 'powershell\System.Runtime.Handles.dll'; Sha256 = '69F9F2DE7BE3094FF2ED1620CB279CFED67CB81527EEFBCC7E7DE9E741C35CE9' }
        @{ Path = 'powershell\System.Runtime.InteropServices.dll'; Sha256 = '3E9FBA6AB2425CFAF4235E6D5DE473D9A6A8C933E0B295B07391C857F477A2AA' }
        @{ Path = 'powershell\System.Runtime.InteropServices.JavaScript.dll'; Sha256 = 'E6A8124CE4D27A72CDA909FA008404FAC3F8315AD97FE73CBEADF6CF86E8B307' }
        @{ Path = 'powershell\System.Runtime.InteropServices.RuntimeInformation.dll'; Sha256 = 'C8AFBC1D13FFF9C61425DAC3020B740B7DCD9D67FBA3CF40FA8369E592F30975' }
        @{ Path = 'powershell\System.Runtime.Intrinsics.dll'; Sha256 = '8DE41C3CFE24B70834B874F4AEFE5A2A8E751BC0BECB384C3B5E10F0BBDBB23B' }
        @{ Path = 'powershell\System.Runtime.Loader.dll'; Sha256 = 'A63795D4C28C38397ED4F32B0559C868768B7E9D81FC99EEE3713C3B2C946859' }
        @{ Path = 'powershell\System.Runtime.Numerics.dll'; Sha256 = 'E19810A039D90CE79716A6C666B6A0AEC3382B471A9C3A91F785EC763446DEE4' }
        @{ Path = 'powershell\System.Runtime.Serialization.dll'; Sha256 = '2618F0A8123B885241D972AF31835A09B0E86338441E62F6EC2F7F29C8C9C27D' }
        @{ Path = 'powershell\System.Runtime.Serialization.Formatters.dll'; Sha256 = '5906F3C1DCD95AFF5AB60A336446452DC3B79B70C16AF6D77F7A4D25BC46ECA2' }
        @{ Path = 'powershell\System.Runtime.Serialization.Json.dll'; Sha256 = '6E04A3888411A86F220EA6BCFC58C07B27BE6FB6AC26CC508EBB989F0D247C3C' }
        @{ Path = 'powershell\System.Runtime.Serialization.Primitives.dll'; Sha256 = 'E0CF358C844A0D1A1EBAC466D21B27E883B37EB53B547322E7228607453F297B' }
        @{ Path = 'powershell\System.Runtime.Serialization.Xml.dll'; Sha256 = 'B7760900AEECF23B003631BF00165D64F648719F647A9CF3C070A1AD22631AC1' }
        @{ Path = 'powershell\System.Security.AccessControl.dll'; Sha256 = '3F18EB4237B985A9C7220A3EDF0B1FFE24EF8AC9A90F0E194C92714268C7F03C' }
        @{ Path = 'powershell\System.Security.Claims.dll'; Sha256 = 'F488E1F2C801BBDF63B94770764E1A495416F7C95BFA38CB1A6FA6321A6755F5' }
        @{ Path = 'powershell\System.Security.Cryptography.Algorithms.dll'; Sha256 = '50349A9D371E6A0315F99A3B5124701FB9E998DF862BE00487098241D45362B9' }
        @{ Path = 'powershell\System.Security.Cryptography.Cng.dll'; Sha256 = '16D31CD78F36F9960E26DFD72BA38DE2C4506947BF92F39A84B2F04FA92990E4' }
        @{ Path = 'powershell\System.Security.Cryptography.Csp.dll'; Sha256 = 'DD008250D96F6A400C5B8FE099988ED1C30CAC610291ECB0B3F85226DD019124' }
        @{ Path = 'powershell\System.Security.Cryptography.dll'; Sha256 = '296DB9D3854DAAF99A51D94F9C3C7105D69B83692519C85B1D34DCA8DB0C2EBE' }
        @{ Path = 'powershell\System.Security.Cryptography.Encoding.dll'; Sha256 = 'ECA6D55DBA6438F4FCEF5530B36D974FD65FE27667341351F825916320C9984A' }
        @{ Path = 'powershell\System.Security.Cryptography.OpenSsl.dll'; Sha256 = 'E46B8D099D96B705F0A990F55EEBF880D155DFEF1F72F05506112078BD76BD4C' }
        @{ Path = 'powershell\System.Security.Cryptography.Pkcs.dll'; Sha256 = 'C8748D7AC4F2A5EAE11D3344C135DDD406FFAF4739AF197B1B4BD8069C1CB629' }
        @{ Path = 'powershell\System.Security.Cryptography.Primitives.dll'; Sha256 = '6053093F24159BF8D7F722FDD765E8D3FFA186287807D1FE7FC6551ACDE9775E' }
        @{ Path = 'powershell\System.Security.Cryptography.ProtectedData.dll'; Sha256 = '049D4050588C29923B88547A1043617E32971CBDD6D3CEAF8916CEC330ABCFE0' }
        @{ Path = 'powershell\System.Security.Cryptography.X509Certificates.dll'; Sha256 = '8ECA6C9F174A8A36D76C96404DD03849B2F4C472BE6639DB7D1A3DC22DF607F8' }
        @{ Path = 'powershell\System.Security.Cryptography.Xml.dll'; Sha256 = '1B75754C26F9C19828B1FC5EF3003EDA0B045F433FF5FD59E0D3D7BB2D8C8483' }
        @{ Path = 'powershell\System.Security.dll'; Sha256 = '1F4FC1434A815BD43EE3B0CBE2E3C242F1A1A72EBEBF729461E1C24461FC2803' }
        @{ Path = 'powershell\System.Security.Permissions.dll'; Sha256 = '51FEEE79153DEDC50781ACF832CE3B97706325817816B43502D1CFF8333DD208' }
        @{ Path = 'powershell\System.Security.Principal.dll'; Sha256 = '4BDC8D4D0FA9A2CD03A82557CB541BD873FDE8A58DA1560EA942030E8348A117' }
        @{ Path = 'powershell\System.Security.Principal.Windows.dll'; Sha256 = 'E4214302E3CF3DCF6586F52E76E229ED51C1590A14F63C53DACF1A31FC1866B7' }
        @{ Path = 'powershell\System.Security.SecureString.dll'; Sha256 = 'B2EABA90BE63EBE0F1694CECDE3980CE54BD5F96ABBCF30F7910DD8478116167' }
        @{ Path = 'powershell\System.ServiceModel.dll'; Sha256 = 'CF390C8379F3249937DA11DAD3A5BA88804A7453503A246BE01FC849B899653B' }
        @{ Path = 'powershell\System.ServiceModel.Duplex.dll'; Sha256 = '5E7D8985922C7D7D673D2D204C2F6D12E3F70F70D0E9FF15507FECD2026A8815' }
        @{ Path = 'powershell\System.ServiceModel.Http.dll'; Sha256 = 'B81177DD258F471687FEA8DFD75C3F2B066F5C49C16EBA5F2D7A8DDD3A81ECA4' }
        @{ Path = 'powershell\System.ServiceModel.NetFramingBase.dll'; Sha256 = '597DF2CD456641225E15D323519B15685B28079AEC3BC3785DFC9C4D70086693' }
        @{ Path = 'powershell\System.ServiceModel.NetTcp.dll'; Sha256 = 'F71AF7126130C9B0FBCEAC2B9A16BE9F5B9F0DCD6D03C2947F49B358633F3D7A' }
        @{ Path = 'powershell\System.ServiceModel.Primitives.dll'; Sha256 = '24A37B0BB2FF7E2B0435AA55CDC9453069C91E1B83E33B6766731C1447690012' }
        @{ Path = 'powershell\System.ServiceModel.Security.dll'; Sha256 = '99EC51765CF53B36DC1064A48DB4C910EDB17C92E176E03B947E5E200B82F7D2' }
        @{ Path = 'powershell\System.ServiceModel.Syndication.dll'; Sha256 = '96EC714B56A47E98CB8F8B807AEEDCF51A45416CC4FA3A5C153896B86087425F' }
        @{ Path = 'powershell\System.ServiceModel.Web.dll'; Sha256 = '81101A916C962ECB064C5AA411CD4DC5C6E9FAD14CF96161E86609E389A606E9' }
        @{ Path = 'powershell\System.ServiceProcess.dll'; Sha256 = 'ABC5A4EF4E2F2971FEF4FCA35BBBFBC36FF4F61D2AB9E104CF8B20A39699F113' }
        @{ Path = 'powershell\System.ServiceProcess.ServiceController.dll'; Sha256 = '58628BC2C041070ACC19F8671672AB71301362DADAF5C7F9A0F59EF799749225' }
        @{ Path = 'powershell\System.Speech.dll'; Sha256 = '52C64F9B3DE7D8DBF9815B4F8D9FEA430A605EDB3B2EE1D6F1A673E1494C4B52' }
        @{ Path = 'powershell\System.Text.Encoding.CodePages.dll'; Sha256 = 'FC36737192E4BEAE90A4C38F6F9BC4B6843702DD75006A0ACCB47515B81A8130' }
        @{ Path = 'powershell\System.Text.Encoding.dll'; Sha256 = 'BAB4C129D6A7B1E58B964D2B471836A38C52A05FFAA016E6F32F6A9403196632' }
        @{ Path = 'powershell\System.Text.Encoding.Extensions.dll'; Sha256 = '2E1B01978EF452AAD520C53E334D210499693E68DCAE8648842BC8BCCD61386C' }
        @{ Path = 'powershell\System.Text.Encodings.Web.dll'; Sha256 = '1F57DBF326150BA315A072C6FAD9D3977691F202078BCBE086AE479C4C297017' }
        @{ Path = 'powershell\System.Text.Json.dll'; Sha256 = 'C3DA3B5D7BA2DE439B9552E3E9461603D3E5D95C5DC8856BDFC0AA63B5C1418B' }
        @{ Path = 'powershell\System.Text.RegularExpressions.dll'; Sha256 = '557B4A022C18A6F8206B47C761D919E4DD85CDA8DA432228E2FD0B32BB114DDB' }
        @{ Path = 'powershell\System.Threading.AccessControl.dll'; Sha256 = '5E0D6AC15E329C3CCA8975A4E16B42C5A7C17468D9B2BA55A3EC7F4B197B9E8A' }
        @{ Path = 'powershell\System.Threading.Channels.dll'; Sha256 = 'D4AC2F089BB4168BBFC47344B38895CC99EC3688872E5BF317444030A767A53F' }
        @{ Path = 'powershell\System.Threading.dll'; Sha256 = 'FB90EDB34BC8873953335764CC8A6050615735D2BEBDAB1A218C5C14C0E1EFCC' }
        @{ Path = 'powershell\System.Threading.Overlapped.dll'; Sha256 = '1536288F2F1D84C84C4B52224272A2A9B4FC0A366107F20A01E150D7FE21E978' }
        @{ Path = 'powershell\System.Threading.Tasks.Dataflow.dll'; Sha256 = 'AF0ADDE14A851DB453F3A8C07303ABFE4859C8C774A8F5C57C504FDDFA553991' }
        @{ Path = 'powershell\System.Threading.Tasks.dll'; Sha256 = 'D782470FC752689640CE1373C935C0F124EC930444E6035D0E73959C36BDEAB5' }
        @{ Path = 'powershell\System.Threading.Tasks.Extensions.dll'; Sha256 = 'DDE13122B873626F3F0DAC82F11F2ABAD8C09085F764B008CBF89B41B89631AE' }
        @{ Path = 'powershell\System.Threading.Tasks.Parallel.dll'; Sha256 = 'FB0390627B3DB6D14AA9C33D93155CBFDF99C04076C8DCC1863C13565C7A59B8' }
        @{ Path = 'powershell\System.Threading.Thread.dll'; Sha256 = '1C6E50C171E9C3DC1B1CC62F8D4E9932CED44E0C667BEDF5ADE18AD76EE4CC71' }
        @{ Path = 'powershell\System.Threading.ThreadPool.dll'; Sha256 = 'BDB59623CF3EA46ABF618D6110648E66A6BFE0443ECEB5656A370EA0DA3E6AB4' }
        @{ Path = 'powershell\System.Threading.Timer.dll'; Sha256 = '6EBDA97D2C89299474C22DD6CA74BB2D4C4443D8FC1F7138FFB460184A607947' }
        @{ Path = 'powershell\System.Transactions.dll'; Sha256 = 'E44503F81E81C97FAB7A089343A3E34FFA13BB6A2F6D139465D031C82730FAA0' }
        @{ Path = 'powershell\System.Transactions.Local.dll'; Sha256 = 'B591B446FF4F960E9AB3B76C7DDA48FA48E73A8B8CA5167F5F3AAA979A5D32ED' }
        @{ Path = 'powershell\System.ValueTuple.dll'; Sha256 = '71EA73973C89777A0A044DF5BA2ED6BEC82C04DAB80314AED1F799B1768FB5F9' }
        @{ Path = 'powershell\System.Web.dll'; Sha256 = 'EBC56AE796FD3BD517F2E492C7CD14FA6397EA024108D0FF8B347C2BA5D7826B' }
        @{ Path = 'powershell\System.Web.HttpUtility.dll'; Sha256 = '5054A950F9C0769F5AAA84FB0DA1EC32443D7874745A2C4FF9D65F360594A8F2' }
        @{ Path = 'powershell\System.Web.Services.Description.dll'; Sha256 = '4BA5782889161CB1D0FDB739FF61FBA1B615C321491B76360CE2985B451DF71F' }
        @{ Path = 'powershell\System.Windows.Controls.Ribbon.dll'; Sha256 = 'DFAB25455F85CFDA3A2AD2172095F76B4D330B626F0C2F29F4B665F2725B9E83' }
        @{ Path = 'powershell\System.Windows.dll'; Sha256 = '91620713D53ACE17D8E781E7AE548AFCA1AB7BC8818CC7E8FE9F3F50C6A15B2D' }
        @{ Path = 'powershell\System.Windows.Extensions.dll'; Sha256 = '0CBFE6D3407DCFA7143088F4B84118B879AC4C5FEFA3732A35BB461F1E84431C' }
        @{ Path = 'powershell\System.Windows.Forms.Design.dll'; Sha256 = '384D90F1E24E3B21A78C5D4807DB66B6AC7565DA0EC12A9C1EBD200C4D41AF45' }
        @{ Path = 'powershell\System.Windows.Forms.Design.Editors.dll'; Sha256 = 'C3B381E22397930E994C0D63D152F9FFD40D8CDF03141615FCBE7377E607EAA1' }
        @{ Path = 'powershell\System.Windows.Forms.dll'; Sha256 = '4F7826F150110CF49E5C2C27CD709386829FC6198BF7FA89DF9F2C5AA1E7BDF4' }
        @{ Path = 'powershell\System.Windows.Forms.Primitives.dll'; Sha256 = 'E161AA901933C2CC006B788CB4E36F23BDAECFFE0DADFA756EEDC2DE1246A6D8' }
        @{ Path = 'powershell\System.Windows.Input.Manipulations.dll'; Sha256 = '7A0AF5663039FCA171589D8180AC5C7433937A8F7E07CE71EE523878D6E4FA37' }
        @{ Path = 'powershell\System.Windows.Presentation.dll'; Sha256 = 'E5FD6C416C5905E01F5D749ECA52932D4E98F021FD2E4F060D44D33A5238A951' }
        @{ Path = 'powershell\System.Windows.Primitives.dll'; Sha256 = '75F0267E8E129B92A4A4C4F3DBD2DF8360913FCB32CC840F792B72CD8D83B2D1' }
        @{ Path = 'powershell\System.Xaml.dll'; Sha256 = 'D91025A11C56976EC344CCCDBD5F7DCD24E6824AE1227AAC8A6FB99E70B51ADC' }
        @{ Path = 'powershell\System.Xml.dll'; Sha256 = 'C151E2590A80788F96E70230956851719437E35D76F6ACF912F56DEB029E926B' }
        @{ Path = 'powershell\System.Xml.Linq.dll'; Sha256 = 'A7D22F38C38F157B30BD98D126C07A110484A0E96B6F6BC4CC2BE4E4A22B9122' }
        @{ Path = 'powershell\System.Xml.ReaderWriter.dll'; Sha256 = '1F5B9DED456E239DF3276AEE99010103E20178318D8A7E278C0A054D65A0044D' }
        @{ Path = 'powershell\System.Xml.Serialization.dll'; Sha256 = '2F2A28503FB3E1FD96C1CE07D959317662B1DC7CC7552613E51DC340B343FB3E' }
        @{ Path = 'powershell\System.Xml.XDocument.dll'; Sha256 = 'D42797C42B94B2A5BC36B72458BBE2B3A92606BE548BE3C3E73B3F824DCC1DD8' }
        @{ Path = 'powershell\System.Xml.XmlDocument.dll'; Sha256 = '0F7011900E405220DAFA3B312DEC2BD6AC5C583B535F3C9BF61B0D7CF2D8DA1F' }
        @{ Path = 'powershell\System.Xml.XmlSerializer.dll'; Sha256 = '7B6793989D4CAF79CEBABE79C094495AF7E95C11F0E7B3BDD6676C289F9114BE' }
        @{ Path = 'powershell\System.Xml.XPath.dll'; Sha256 = '743EBB39E16CA97D9D6E41124516620B0DA84401237469A60A54393AE03C6976' }
        @{ Path = 'powershell\System.Xml.XPath.XDocument.dll'; Sha256 = '539420030FD6AFBB9731686C3959F491CA46E687309AE0A762329726349A629C' }
        @{ Path = 'powershell\ThirdPartyNotices.txt'; Sha256 = '75E87B225C91D26C0CCB141C7895D9191CD5E8C376BE3629B237D1B375372453' }
        @{ Path = 'powershell\UIAutomationClient.dll'; Sha256 = 'EA1FA3945257A42CC53FE45CF43DBE4D2D7465118CD52B61536273D4C0344D18' }
        @{ Path = 'powershell\UIAutomationClientSideProviders.dll'; Sha256 = '003BF095CA55E81378003C087F83DED2FBF648FF7E9839D14C20D65C0A7D05F4' }
        @{ Path = 'powershell\UIAutomationProvider.dll'; Sha256 = '53B4D504F3B72DF33AB1C71B1C21109FE429B7644EF327DA34CA5E9808BD4950' }
        @{ Path = 'powershell\UIAutomationTypes.dll'; Sha256 = 'D4643AD6A9899F98D016E305476FE18F881750223F67E8CCC3A2966B33260BC5' }
        @{ Path = 'powershell\vcruntime140_cor3.dll'; Sha256 = 'A9837AD70A8A4FBEFD3BCDB7E9F9B8242AD183131F10BAC6A321DA3958BB90A4' }
        @{ Path = 'powershell\WindowsBase.dll'; Sha256 = '21EFF81B8517A999A69D2E9AF1C962A6497D6E342F3FCF81C5FC1B6E26609722' }
        @{ Path = 'powershell\WindowsFormsIntegration.dll'; Sha256 = '1278888ACBCC593897AFB5E66F0E51EC171BCA1AAD9EF75F6952B691E14580FE' }
        @{ Path = 'powershell\wpfgfx_cor3.dll'; Sha256 = '015FB930E00C60AFA4F9ADE3230C7B5BEC009C38CDE5F404F580B3F62B246070' }
        @{ Path = 'sqlite-tools\sqlite3.exe'; Sha256 = '12FCFACBA589EC810D824688074C7B5065E0F117378FC5A50A3816A9DC158B18' }
    )
}

# SIG # Begin signature block
# MIImKgYJKoZIhvcNAQcCoIImGzCCJhcCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCBSoT4zNrE+rywF
# +rHLwPloDSG6itLntyDTKbAOkXq1dKCCDW8wggZyMIIEWqADAgECAghkM1HTxzif
# CDANBgkqhkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMx
# EDAOBgNVBAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8G
# A1UEAwwoU1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAe
# Fw0xNjA2MjQyMDQ0MzBaFw0zMTA2MjQyMDQ0MzBaMHgxCzAJBgNVBAYTAlVTMQ4w
# DAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENv
# cnAxNDAyBgNVBAMMK1NTTC5jb20gQ29kZSBTaWduaW5nIEludGVybWVkaWF0ZSBD
# QSBSU0EgUjEwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCfgxNzqrDG
# bSHL24t6h3TQcdyOl3Ka5LuINLTdgAPGL0WkdJq/Hg9Q6p5tePOf+lEmqT2d0bKU
# Vz77OYkbkStW72fL5gvjDjmMxjX0jD3dJekBrBdCfVgWQNz51ShEHZVkMGE6ZPKX
# 13NMfXsjAm3zdetVPW+qLcSvvnSsXf5qtvzqXHnpD0OctVIFD+8+sbGP0EmtpuNC
# GVQ/8y8Ooct8/hP5IznaJRy4PgBKOm8yMDdkHseudQfYVdIYyQ6KvKNc8HwKp4WB
# wg6vj5lc02AlvINaaRwlE81y9eucgJvcLGfE3ckJmNVz68Qho+Uyjj4vUpjGYDdk
# jLJvSlRyGMwnh/rNdaJjIUy1PWT9K6abVa8mTGC0uVz+q0O9rdATZlAfC9KJpv/X
# gAbxwxECMzNhF/dWH44vO2jnFfF3VkopngPawismYTJboFblSSmNNqf1x1KiVgMg
# Lzh4gL32Bq5BNMuURb2bx4kYHwu6/6muakCZE93vUN8BuvIE1tAx3zQ4XldbyDge
# VtSsSKbt//m4wTvtwiS+RGCnd83VPZhZtEPqqmB9zcLlL/Hr9dQg1Zc0bl0EawUR
# 0tOSjAknRO1PNTFGfnQZBWLsiePqI3CY5NEv1IoTGEaTZeVYc9NMPSd6Ij/D+KNV
# t/nmh4LsRR7Fbjp8sU65q2j3m2PVkUG8qQIDAQABo4H7MIH4MA8GA1UdEwEB/wQF
# MAMBAf8wHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKSle44gCUNplkwMAYIKwYBBQUH
# AQEEJDAiMCAGCCsGAQUFBzABhhRodHRwOi8vb2NzcHMuc3NsLmNvbTARBgNVHSAE
# CjAIMAYGBFUdIAAwEwYDVR0lBAwwCgYIKwYBBQUHAwMwOwYDVR0fBDQwMjAwoC6g
# LIYqaHR0cDovL2NybHMuc3NsLmNvbS9zc2wuY29tLXJzYS1Sb290Q0EuY3JsMB0G
# A1UdDgQWBBRUwv4QlQCTzWr158DX2bJLuI8M4zAOBgNVHQ8BAf8EBAMCAYYwDQYJ
# KoZIhvcNAQELBQADggIBAPUPJodwr5miyvXWyfCNZj05gtOII9iCv49UhCe204MH
# 154niU2EjlTRIO5gQ9tXQjzHsJX2vszqoz2OTwbGK1mGf+tzG8rlQCbgPW/M9r1x
# xs19DiBAOdYF0q+UCL9/wlG3K7V7gyHwY9rlnOFpLnUdTsthHvWlM98CnRXZ7WmT
# V7pGRS6AvGW+5xI+3kf/kJwQrfZWsqTU+tb8LryXIbN2g9KR+gZQ0bGAKID+260P
# Z+34fdzZcFt6umi1s0pmF4/n8OdX3Wn+vF7h1YyfE7uVmhX7eSuF1W0+Z0duGwdc
# +1RFDxYRLhHDsLy1bhwzV5Qe/kI0Ro4xUE7bM1eV+jjk5hLbq1guRbfZIsr0WkdJ
# LCjoT4xCPGRo6eZDrBmRqccTgl/8cQo3t51Qezxd96JSgjXktefTCm9r/o35pNfV
# HUvnfWII+NnXrJlJ27WEQRQu9i5gl1NLmv7xiHp0up516eDap8nMLDt7TAp4z5T3
# NmC2gzyKVMtODWgqlBF1JhTqIDfM63kXdlV4cW3iSTgzN9vkbFnHI2LmvM4uVEv9
# XgMqyN0eS3FE0HU+MWJliymm7STheh2ENH+kF3y0rH0/NVjLw78a3Z9UVm1F5VPz
# iIorMaPKPlDRADTsJwjDZ8Zc6Gi/zy4WZbg8Zv87spWrmo2dzJTw7XhQf+xkR6Od
# MIIG9TCCBN2gAwIBAgIQBof4ljXihJpmCqqt2mhAWzANBgkqhkiG9w0BAQsFADB4
# MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24x
# ETAPBgNVBAoMCFNTTCBDb3JwMTQwMgYDVQQDDCtTU0wuY29tIENvZGUgU2lnbmlu
# ZyBJbnRlcm1lZGlhdGUgQ0EgUlNBIFIxMB4XDTI2MTAxMzAyNDgwMloXDTI3MTAx
# MzAyNDgwMlowXDELMAkGA1UEBhMCRlIxGzAZBgNVBAcMEkNoYW50ZWxvdXAtRW4t
# QnJpZTEXMBUGA1UECgwOTmljb2xhcyBGYWJlcnQxFzAVBgNVBAMMDk5pY29sYXMg
# RmFiZXJ0MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAsg6CT0mFQ4jB
# V2plIS4uWFSoVqRHd82Y7XYZ4CUTe/7nPBRUlXXdKTZMMHzGgiG8dEXNE8K1Xe90
# Dgl/FnorzAFlrNWSwf6t27UAUw9xkqtRDVVpVgpixpWkAwjcQeLG+YMqBkGbFi35
# TGvS23lPFWvLp4DxARrv15MtZ/NjNTCAAGUlMP2hFVBknEmrnYjEGyeJ93sl20RS
# WXQQLNqlenBdkGCrQW4XjHtRjJAEqAC68hN6nWevopSQ8CLUV7A1RFfHFarDrzrL
# zr0/NjIdSyIfM9hShln31NDrktB6Ups2XIyrtPDNB7fjkW4jpLlOqQGfYKsU9ErE
# 4SnFsh0yOOjitegyh1RvZ9wH++3DF4CmJfTli5l/gEIm8xCCryxI+K5EogW3wu1y
# u8NT2hcvHjdh7OpRyPyFAuLZ8MfX7kPAJpnuCeOuktzY/20eVD8bDglj+4zgqzsn
# cR/t6T/7w1/HxpRyrVoKvEyRx+mphYh5jMdEa0BjxOL0vAJpdGZSfXGmPm/yPqRn
# 5STTkMtzkVQXPbcvgKM0luzFcQKPHk3qdHLEXa8gf93ktYDbLE5Wd2UHrXz3SZxN
# URHPdIXCr1qgrqQve7041kMpzrkDI5DnG2lvRG4108gp02bHG0muKyZlDdCOra7h
# Zonu2nO79sFallruzzNi0o994PoWksUCAwEAAaOCAZUwggGRMAwGA1UdEwEB/wQC
# MAAwHwYDVR0jBBgwFoAUVML+EJUAk81q9efA19myS7iPDOMwegYIKwYBBQUHAQEE
# bjBsMEgGCCsGAQUFBzAChjxodHRwOi8vY2VydC5zc2wuY29tL1NTTGNvbS1TdWJD
# QS1Db2RlU2lnbmluZy1SU0EtNDA5Ni1SMS5jZXIwIAYIKwYBBQUHMAGGFGh0dHA6
# Ly9vY3Nwcy5zc2wuY29tMFEGA1UdIARKMEgwCAYGZ4EMAQQBMDwGDCsGAQQBgqkw
# AQMDATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3JlcG9zaXRv
# cnkwEwYDVR0lBAwwCgYIKwYBBQUHAwMwTQYDVR0fBEYwRDBCoECgPoY8aHR0cDov
# L2NybHMuc3NsLmNvbS9TU0xjb20tU3ViQ0EtQ29kZVNpZ25pbmctUlNBLTQwOTYt
# UjEuY3JsMB0GA1UdDgQWBBRoUx3630l9wA1fUpkKkw2GUIxl/jAOBgNVHQ8BAf8E
# BAMCB4AwDQYJKoZIhvcNAQELBQADggIBAE3oj6cNuwlDToi1BwjgsA5djfRN4DIi
# BYDFZIRYaIRe/rEdnItz3aqQQdFuwXnJA/MQEmi2WAGek8GeZF+R41s8FbcDxBUE
# BoSt98TuBE+0xgxQWDiPhhXaX1Aw9V0GF4ZnlfCSw1eu2KiASaKn7Bo0PLbEAXff
# vftRXof/kyqtw8iID6I4Rhrf5DI3WVZQodakUUmWnbnziWvEZOWbNOfzwP+7BwEt
# 7jQANfbmEfb4p75rfy5dQVwniTDSvdo6xkrbe1Cr93GS7cJta18IG5CoIVUmdK+s
# W38B1sLuy8Mi0MstMXV3004yaRuzLdNaAM0f9WAFerxemiQC0kdmA44/lWV3lVkM
# WJSwkHBkkSg8Eh0hxcGzTH2xmtDhLJHNNLRwkI9u2Ur+HbLCt50oBgSV8BcCs/1i
# qi884iC/yuX+HIv9YgTUNZ8c4lLaq4VuliJpXLu2buHIsTkO0v0+5oCM91zjTVZm
# ULeH38N0Vr83psiJVuBSxQyt5nRVrpYz7FACq5gtXELkyViq/rGOlJKaRrgQ6WWq
# eoIXqKhVFAdP/jAEm2M8ezoVYsUgPyKY2OcuecV9coulAcxUIUydx6qYiOfsGj5u
# Dy7l4aYjvB771wkUMzUQwxzcDYXJtMMTaWRe6n9EemR67jc73u5CJyFg3PfA5WR1
# wZislcdCZuS6MYIYETCCGA0CAQEwgYwweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgM
# BVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIG
# A1UEAwwrU1NMLmNvbSBDb2RlIFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBS
# MQIQBof4ljXihJpmCqqt2mhAWzANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3
# AgEMMQowCKACgAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCC+ZPh9sEF0
# uJ0AAAEPCqBnXFej02oZ4JiSkSiHmKH3XzANBgkqhkiG9w0BAQEFAASCAgAvoShi
# t2luMXbVB43z30sHuZf7mZh1LETRNMepgkY3ATwpq6b/VVw8lKmh1kA9mQ+xs4wB
# fM3MCrgOqLWQTNSdz/MNTiX56ztfCkuek5HyulOH4hax001LNgM8xvbwh8xJ/pWQ
# ZWmB3v/Tejxcp7ZZfW7zqyQeiZWtnGFOUcIWtHFCoCRKtdCDFR1y1kuOpUDK+d5h
# BFNiYPsUDdyKZXs1P76my0ncL6hGvY443HISo9Wnqs0Ut810LUSUbygA5f6+yWgz
# qLN1Qbs1UMCUno0giKoBkB9L+hbqFC3pikrHA3cfyq3R/VrOTDJJHJzCpb1gJrlR
# wAwBKI6mBIofwM2D756/BvYAUTkq3R0xJ61vdIr5cFnQ65+7w4r94fuZGBrbeqZG
# Zg0zOjKqcDN/OkDgGnPZ/2/aABXyr5TFWqjow7dmf5ng0BI67ddbbb+XayekV/gH
# wchlyTVwZUbVHwxVzYb6e49vSwv8BOPSN1yBkkO3JYVSJ4eI2+EuZlgRlE23GdqZ
# AQ8Q2qKdbBcfuY49azd7POvVm427AkCDgmV5DdoBcnNjuGJorpHNkVrzrMEf19Ex
# i/bIE1vHXK6QrfL3R/ebnWU86lQwzSQaOcz/vVVeMAEoJFKN9Y8jB4qgabp55X3b
# rPvcQ5bJiCp9uB8/KNiTTJ3akzkRSeCuJKcC96GCFM4wghTKBgorBgEEAYI3AwMB
# MYIUujCCFLYGCSqGSIb3DQEHAqCCFKcwghSjAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEII28ywbr1o+TnXwdyBjXGw1AF6yEQ80PVam4L4bVQ9lFAghXPUkWMQXL
# pBgPMjAyNjEyMzExNjQ1MzZaMAMCAQECECnqLuA7H53CBf3nrgyb6UegghGnMIIE
# 8zCCAtugAwIBAgIQVEP4N71a7hgBhHK4XNqO4zANBgkqhkiG9w0BAQsFADByMQsw
# CQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24xETAP
# BgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFtcGluZyBJ
# c3N1aW5nIFJTQSBDQSAyMB4XDTI2MDYxMjE3MjI0NloXDTM2MDYwOTE3MjI0NVow
# bjELMAkGA1UEBhMCVVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9u
# MREwDwYDVQQKDAhTU0wgQ29ycDEqMCgGA1UEAwwhU1NMLmNvbSBUaW1lc3RhbXBp
# bmcgVW5pdCAyMDI2IEUxMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE6CWLuGYT
# LkiSOPMLNskOBthXsIhRSA46feOQwvSLcDaNh6vxUzBKEx1KdFBRFs7OHrnH/K0V
# A6MbDQIFpUg0PaOCAVIwggFOMB8GA1UdIwQYMBaAFHCaZcFDgKP86bFkiW7xMJwJ
# Icl8ME0GCCsGAQUFBwEBBEEwPzA9BggrBgEFBQcwAoYxaHR0cDovL2NlcnQuc3Ns
# LmNvbS9TU0wuY29tLXRpbWVTdGFtcGluZy1JLVIyLmNlcjBRBgNVHSAESjBIMDwG
# DCsGAQQBgqkwAQMGATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29t
# L3JlcG9zaXRvcnkwCAYGZ4EMAQQCMBYGA1UdJQEB/wQMMAoGCCsGAQUFBwMIMEIG
# A1UdHwQ7MDkwN6A1oDOGMWh0dHA6Ly9jcmxzLnNzbC5jb20vU1NMLmNvbS10aW1l
# U3RhbXBpbmctSS1SMi5jcmwwHQYDVR0OBBYEFCesA1a6KGq6FzuDPUB/eagk7MM8
# MA4GA1UdDwEB/wQEAwIHgDANBgkqhkiG9w0BAQsFAAOCAgEAT3ZuzvwDnsIZTXBn
# +hjmuBXgzB12fbYxT9uYe6ZvhvpbZWKcyDQgacETkPw8k6yeqnYCYyFZ063lMPEq
# AhAD2nMG614Zh7PtHW9DWqfsgivxbPYBeN+t7UxgkYT3expbWMdPEqBtWVyHOvLc
# KvMxgJWfJjANwVkwVDfky/j7cf28+iimN8PKc7S/u8/LenRRnV2W2YfncRnkz9Cf
# s5nRDzaZguiHrrp2GxwgnNQSH4GBjHOl3PzLsnVbGoZKi4ZEjgXups4mGGOK7+GB
# 2HAlQn+OS944cHqlkH0gElt2WezoCNRpELph9qaxuBnjSEqXWWfgE6yGBwO0uxKN
# qpWVTHmAwr6SvBPofxubXIuEn9ivR4CLOuAxUSrJ41ZBg/qqG0oJjF6GkRKbxq7c
# yWSkEZYJhmKCg2Hg5fXHagOxiwbmn5JPZ1vhWCrbk3v/dTx2gvTK5+erC5H9/rTc
# ljUI776yd2rfhjfkpvyAsbtXs4D7nrnw8i9wor5+fdtRSJBVxqzLmykFftoL0Up2
# Q++tyKCUdribdcnrB4HKS3s+t3AjdcbA06DCL8GifQi9fL0yRBRNlA4o6BP+Sr75
# 5MaCNjURYZDvDyxJHBBT7cqjZIwsiR8s+6860noFbBBtdge2Iw7CPC/1Q31I27hV
# olS7B0yao3v8X2MtWy3msZlXTcEwggXdMIIDxaADAgECAgh7LJvTFoAymTANBgkq
# hkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNV
# BAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8GA1UEAwwo
# U1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAeFw0xNjAy
# MTIxNzM5MzlaFw00MTAyMTIxNzM5MzlaMHwxCzAJBgNVBAYTAlVTMQ4wDAYDVQQI
# DAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjEYMBYGA1UECgwPU1NMIENvcnBvcmF0
# aW9uMTEwLwYDVQQDDChTU0wuY29tIFJvb3QgQ2VydGlmaWNhdGlvbiBBdXRob3Jp
# dHkgUlNBMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA+Q/doyt9y9Aq
# /uxnhabnLhu6d+Hj9a+k7PpKXZHEV0drGHdrdvL9k+Q9D8IWngtmw1aUnheDhc5W
# 7/IW/QBi9SIJVOhlF05BueBPRpeqG8i4bmJeabFf2yoCfvxsyvNB2O3Q6Pw/YUjt
# sAMUHRAOSxngu07shmX/NvNeZwILnYZVYf16OO3+4hkAt2+hUGJ1dDyg+sglkrRu
# eiLH+B6h47LdkTGrKx0E/6VKBDfphaQzK/3i1lU0fBmkSmjHsqjTt8qhk4jrwZe8
# jPkd2SKEJHTHBD1qqSmTzOu4W+H+XyWqNFjIwSNUnRuYEcM4nH49hmylD0CGfAL0
# XAJPKMuucZ8POsgz/hElNer8usVgPdl8GNWyqdN1eANyIso6wx/vLOUuqfqeLLZR
# Rv2vA9bqYGjqhRY2a4XpHsCz3cQk3IAqgUFtlD7I4MmBQQCeXr9/xQiYohgsQkCz
# +W84J0tOgPQ9gUfgiHzqHM61dVxRLhwrfxpyKOcAtdF0xtfkn60Hk7ZTNTX8N+TD
# 9l0WviFz3pIK+KBjaryWkmo++LxlVZve9Q2JJgT8JRqmJWnLwm3KfOJZX5es6+8u
# yLzXG1k8K8zyGciTaydjGc/86Sb4ynGbf5P+NGeETpnr/LN4CTNwumamdu0bc+sa
# pQ3EIhMglFYKTixsTrH9z5wJuqIz7YcCAwEAAaNjMGEwHQYDVR0OBBYEFN0ECQei
# 9Xp9UlMSkpXuOIAlDaZZMA8GA1UdEwEB/wQFMAMBAf8wHwYDVR0jBBgwFoAU3QQJ
# B6L1en1SUxKSle44gCUNplkwDgYDVR0PAQH/BAQDAgGGMA0GCSqGSIb3DQEBCwUA
# A4ICAQAgGBGUKfsmnRweHnBh8ZVyk3EkrWiTWI4yrxuzcAP8JSt0hZA9eGr0uYul
# lzu1GJG7Hqf5QFuR+VWZrx4R0Fwdp2bjsZQHDDI5puobsHnYHZxwROOK3cT5lR+K
# OEM/AYWlR6c9RrK85SJo93uc2Cw+CiHILTOsv8WBmTF0wXVxxb6x8CNF9J1r/Blj
# naO8BMYYCyW7U4kPs4BQ3kXuRH+rlHhkmNP2KN2H2HBldPsOuRPrpw9hqTKWzN67
# 7WNMGLupQPegVG4giHF1GOp6tDRy4CMnd1y2kOqGJUCr7zMPy5+CvqIg+/a1LRrm
# woWxdA/7yGUCpFIBR91JIsG/2OtrrH7e7GMzFbcjCI/GD41BWt2OxbmP5UU/eNu6
# 0htAsf5xTT/ggaK6XrTsFeCT3QgffuFVmQsh3pOeCvvmo0m9NjD+53eyoHWXtS2B
# iBdlIPfakACfyVLMMso1fPU9D9gr1/UmbMkGNJYW6nBZGjJ5eQu2iH8PUkg9v2zY
# okQu0U63cljTiROV/kSr+NeLG26cvCygW9VqAK9fN+HV+hALmJyG5yaPzvDsbopX
# C4DjTrLAoGNhkLpVaDd0araS25+hhiK2ZScO7LafQmDkZ8K12kELxNOLYRu8+h+R
# K9dEB166KazZxenvU0ha64DxKFghzbAGVfsnP1OQcKkEHlcnuTCCBsswggSzoAMC
# AQICEFKdu8K4iYf1g4DgsOuiBjYwDQYJKoZIhvcNAQELBQAwfDELMAkGA1UEBhMC
# VVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMRgwFgYDVQQKDA9T
# U0wgQ29ycG9yYXRpb24xMTAvBgNVBAMMKFNTTC5jb20gUm9vdCBDZXJ0aWZpY2F0
# aW9uIEF1dGhvcml0eSBSU0EwHhcNMjYwNjEyMTY0MjE1WhcNNDEwMjEyMTczOTM5
# WjByMQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0
# b24xETAPBgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFt
# cGluZyBJc3N1aW5nIFJTQSBDQSAyMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIIC
# CgKCAgEAny+r5nNNkLwxRps2B3laUGNU9y7vWiJ5013yf0iXz65bQdwa9bjj8l/S
# keXqHGqfSh2Foae+80E8mDEf93oIwjsy2CX2cXmKxqtF8HJGYB4f6yRhKED50wkb
# OysL02IXf+/EZna44jffhhVz4OU/k52xQ/PnIg/uFhc2Wk+Sc/CHqAr+lYVkPz7L
# y5RqB9f1RKGr9JC37W1LgVdHC50dNIdsa3QXPhltYZubR3npE4Bbfi0joUW5n5O0
# ayweN45R/YVLxA0YGlp1OHVfVnsqXq8bhnw1Lc4kjJ6XOgXlOlw/a8ze57TvbduZ
# l3ehewTmvO0Aky/nqOWDS9IPPxdxdG6vprBbSuHlxNANBAbHTiFgkfZmf0dZYlT/
# AnZIoFxAq0HILPolf4OgWgET76SiWSlm2XYRIXwVjpeqG0plvXwRIQBzSiEJj7Qe
# QFnCvHx4gQMINvN3+yG/1rxhEbajGve0tTP3lX4PPOHVAE0QJp4ZzPI1YYJkhVRr
# iVVxVRU4Fsg4BPwP6I+YLmHb1tZ4RLwOFNLh/gJYDgPlChCoxOogFxXgwPZZrDyE
# RYB0aeOexW0OKacN4RRu9cqF2KKu/Ab5AL7eYDLVGUPrEEyYbIMApVKqpebc0/jD
# QniC+3rkauRAjgVc8m1ip/CQgG1Dw4Z9ulVRAY9VR6Za26LsTbUCAwEAAaOCAVEw
# ggFNMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKS
# le44gCUNplkwTQYIKwYBBQUHAQEEQTA/MD0GCCsGAQUFBzAChjFodHRwOi8vY2Vy
# dC5zc2wuY29tL1NTTGNvbS1Sb290Q0EtUlNBLTQwOTYtUjEuY2VyMD8GA1UdIAQ4
# MDYwNAYEVR0gADAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3Jl
# cG9zaXRvcnkwEwYDVR0lBAwwCgYIKwYBBQUHAwgwQgYDVR0fBDswOTA3oDWgM4Yx
# aHR0cDovL2NybHMuc3NsLmNvbS9TU0xjb20tUm9vdENBLVJTQS00MDk2LVIxLmNy
# bDAdBgNVHQ4EFgQUcJplwUOAo/zpsWSJbvEwnAkhyXwwDgYDVR0PAQH/BAQDAgGG
# MA0GCSqGSIb3DQEBCwUAA4ICAQBlFFvNMemA6iBiBYo56IKQjWhWuQaYKuo4qpf0
# KJNERAt1gz+HsA2SL3xA/V+EA8SRPNP9SvX0is+5mDsppYvpKyYGqYP36YFW0mbF
# 1F0ZtXxumCUUO/ZV5mBNKDf5Q4PY7Qb0eWAepUc0rNJr/Mvn5ZiXfJPxDb2xmcg8
# aRD652/nr+Ork2UBP0E43iJdI4LF7Vs29R3SGRLYZOxM15DI4QebsKRl0KDlf4Om
# YGCKc7umTxibkZtN1C1KWgnf9jadU/JwnySaYEBgx6/v+FVC6SGONziY7TcvI9MV
# +qYxHUPlOm6AaQP2dS4bjWXnm86ldCbUkxtOACumSfT97077JNiVa7PZ1IBkd/2P
# E1AC8gs7U+/Yk1BN9XRPIi15k/uA1xF9oeee5KGjyiGKkqIT7W8QkgUT5zeCinFK
# kcKafZMcROSVYpXtmtQqGGR2g4uPYqJ0K1hms6gJXrHt/34p8M9PrV8oNWe0Zl1E
# rDMtXndUg3qhJL4pA3ZUlo7w5lM5ml+A7ijr/3Gk2v4QRoDeE2ShmTXdHgtqo8L/
# fT119mYcETycE2NYGRXsBl3N0rzDsHRr8P3TrprqhRrX04iS0P7eQ+lDxgS3yhGn
# 3OzWGhDt9Gf2x1qe0/qdhFAVOkXxzMZz4Uat6xsAfzX0+/m8GEKW5Ojw/HY+kLvV
# wzSPOzGCAlYwggJSAgEBMIGGMHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhh
# czEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMM
# JVNTTC5jb20gVGltZXN0YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4Y
# AYRyuFzajuMwCwYJYIZIAWUDBAIBoIIBYDAaBgkqhkiG9w0BCQMxDQYLKoZIhvcN
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIzMTE2NDUzNlowKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEIHOB
# hUxtZ6VUSu7U65bWRXt90/nHMHWY5RlS0DucBdaSMIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIERzBFAiEAkUBpkdc4w8iY4eHTFBEDaUtW6MfBWd524SpQpYgdTSMCIG9H
# yri5uFKM/ZUtboKEb9s0tUtzoBi2YuoP/13cvcvb
# SIG # End signature block
