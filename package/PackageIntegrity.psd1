@{
    SchemaVersion = 1
    Algorithm = 'SHA256'
    SignerThumbprint = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'
    Version = '3.3.1'
    Files = @(
        @{ Path = 'CHANGELOG.md'; Sha256 = '659A454F694DCBBA2233232F5E6B68664B628E751551C7051078AC04DCB74E73' }
        @{ Path = 'Database-Storage.cmd'; Sha256 = 'F7F29B9185FB1FC0852B2369F17617BB3BE2BAFCD6482061F63FD984C8C49A6C' }
        @{ Path = 'Database-Storage.ps1'; Sha256 = '869133B1D4AB6D393B3D5EBD489C1C01518EE051D0381B0D18C2471CEE4D68BD' }
        @{ Path = 'docs\ExchangeLogReport-Guide.html'; Sha256 = '60BF0B2C083F5E1CFEB4560B2659E0A65056C56C47EE084981CB6050CE1FA71D' }
        @{ Path = 'docs\ExchangeLogReport-UserGuide.html'; Sha256 = 'A2CB4289F4C5173D32BFAD75817A424F4635193148871F641AA3009C061FBF5F' }
        @{ Path = 'engine\ExchangeLogReport.Engine.dll'; Sha256 = '80FE462BEE5DA8E115A739D23AB1ECC50772A2AEF5DED088C8B03FC6846D0CF5' }
        @{ Path = 'engine\ExchangeLogReport.Engine.json'; Sha256 = '7563337251E6E5F0DAC1AE87D52F3576BF8B80C894D9C603FB8EA71C8AD08374' }
        @{ Path = 'ExchangeLogReport.psd1'; Sha256 = 'EF576E10D1F9B509D840E0D00B00362E2C93316F04C839E61E242164518FEEF6' }
        @{ Path = 'ExchangeLogReport.psm1'; Sha256 = 'BF853988ACF63819CCCD3C0AD190980DA34BD3C9D545E35B5C02135A81D991C6' }
        @{ Path = 'Invoke-ExchangeLogReport.ps1'; Sha256 = 'E77E94C645450B26E8C05CA3862ED13ED3CBA7BE99175790BB50E9EF3D687783' }
        @{ Path = 'lib\sqlite\Microsoft.Data.Sqlite.dll'; Sha256 = '18088975944EBF82225E4584991736BE68C2B941EC19A748D7DD65DF89872A3B' }
        @{ Path = 'lib\sqlite\runtimes\win-arm64\e_sqlite3.dll'; Sha256 = '549B40E3B7CB088AE09A27EDE1DB9BFBA465CA1EBB12573E0C7326DE63AE47D3' }
        @{ Path = 'lib\sqlite\runtimes\win-x64\e_sqlite3.dll'; Sha256 = '922AB7FF7E47EF2694CA5F62ADBEFCC44C637BF5D082488C286816ED5D06363F' }
        @{ Path = 'lib\sqlite\SQLitePCLRaw.batteries_v2.dll'; Sha256 = '1EE3C6FF4D39171690D6FF6F84B4D876ED038CA28E39BB6E74995F52D2AACF8B' }
        @{ Path = 'lib\sqlite\SQLitePCLRaw.core.dll'; Sha256 = '4EB1F407F1A8EF795853C95AF73EDFB9AA7777E8C11AAFE04612691337CCEA08' }
        @{ Path = 'lib\sqlite\SQLitePCLRaw.provider.e_sqlite3.dll'; Sha256 = '7CD7EF412249B59DD8A8483DDD5E1C33C5C5CF91E9A3937D986E8387BE20415B' }
        @{ Path = 'LICENSE'; Sha256 = '58454E0F809A2CCB776B41855D27BA7581AE1AC1289F499341205FF4B829C3F6' }
        @{ Path = 'product.json'; Sha256 = '8C004F3D32E289EE289F3ACFF9B67F4428B11D5A80ABACE4A4C635F49A90D9FA' }
        @{ Path = 'README.md'; Sha256 = '443F4D9561780BB778063755BFCDE40A507891FA14454EFB79CD07F2C40C033C' }
        @{ Path = 'Run-Collector.cmd'; Sha256 = 'BB100119FF49AB3E452CEC257F1E31DD917B270CE2C1CBBC2EC542A174ABDC4D' }
        @{ Path = 'SECURITY.md'; Sha256 = '752D9629807F89223F718F4C81C8566C9928D427080A10A788BFDC1D0ECCA1C5' }
        @{ Path = 'sqlite-tools\NOTICE.txt'; Sha256 = '467D2CF0FC5FAAB9AD273B4DA848F60977F7B47CC4A41EC96DC950E135FC06F3' }
        @{ Path = 'src\Engine.Anonymise.cs'; Sha256 = 'E5A49EEAAF2D92884F2A0BC26985288A09B35189E26E5282F974939811AE5CC0' }
        @{ Path = 'src\Engine.Chronology.cs'; Sha256 = 'F336CC298463BEAE183FE9AE4B7582A8449A8C2549F08B57CEDA32C0604013B9' }
        @{ Path = 'src\Engine.CollectAuth.cs'; Sha256 = '5C9359BE056BF353B1B9F3A82D4A4D5DE791289A0685D8A238D5ECBD81ABABAD' }
        @{ Path = 'src\Engine.CollectCounters.cs'; Sha256 = 'D953A03C4974F65ADF3D8A72C05527BC2EE3FF612D94084A2E957569559EE5E5' }
        @{ Path = 'src\Engine.CollectEws.cs'; Sha256 = '65A9D89FE0870720DA6CE7FFBBBD7A9008A98327E05FDDEA7563EB9C88997464' }
        @{ Path = 'src\Engine.Collector.cs'; Sha256 = 'B5E98FC281BC7C7B700960684A2D03368629609E3EAFF46B551BC8C1D29B1A75' }
        @{ Path = 'src\Engine.CollectPerfLog.cs'; Sha256 = '0A23DE126439567C064969F732C042A59B4588367E0196C7073D8766E9EFE9B5' }
        @{ Path = 'src\Engine.CollectSizes.cs'; Sha256 = 'A2B729E0AC2C3E729DE126E973A9D7FD7DEC1F0F449AAD7C9BCA570134395604' }
        @{ Path = 'src\Engine.CollectSmtpStats.cs'; Sha256 = '029973A0C701C95714A36AFFFF35B453651F891DD8F7DCB411EA66D0C6506F78' }
        @{ Path = 'src\Engine.CollectTransport.cs'; Sha256 = 'AC0ED9395A67E1FBBB6E8E8175C12572CCC6C5872233D85DB320BBF9F7A9A92A' }
        @{ Path = 'src\Engine.CounterCatalogue.cs'; Sha256 = '3B091A73DB9907791F0A532FDBA795ADDA4936128BD57A549BF98FCF436E3A28' }
        @{ Path = 'src\Engine.CounterSet.cs'; Sha256 = 'D93AEFB99F49B40646211AC5C18467FF862577CF451F673DB651A119D5A92198' }
        @{ Path = 'src\Engine.Device.cs'; Sha256 = 'D2D0FFFD12CD4A00EAE44D528EE379BB6E5D18752688193ACEE4FA7E2484CFBF' }
        @{ Path = 'src\Engine.Directory.cs'; Sha256 = 'A99ED4C36CE6C41838A78C152E651FDFE9C4D673C98E253825578C43E9080C48' }
        @{ Path = 'src\Engine.Identity.cs'; Sha256 = 'DA7B3E1AD90DF453B0B98E8212DE54125DBC12D1008E0D8C629BC5EF84B52E93' }
        @{ Path = 'src\Engine.Integrity.cs'; Sha256 = '4314588B8B4C637FE3DACBF59B3D26BF4DB6804691196349FC3F69DACDFDA6B6' }
        @{ Path = 'src\Engine.Mail.cs'; Sha256 = 'A45221D0B03CD82DC3A425FC3EAD445DA3A5899DCCB4AB503EC71877ED4E8EA6' }
        @{ Path = 'src\Engine.MailStatHour.cs'; Sha256 = '6DFBD5B702B10FFD9513EBBD11762EEAF11913EAE41C01BBC2833E1761A8BFE0' }
        @{ Path = 'src\Engine.Pipeline.cs'; Sha256 = 'CEDB7F6453F725C2F661DFCB5FA48C59CBC5B86BBEF46C3652E60CAEF2A224E8' }
        @{ Path = 'src\Engine.Prepared.cs'; Sha256 = 'C38202A69D0493C913D51583B268474A1E4B9BD8F11742E0B78E7869DA8C4FF7' }
        @{ Path = 'src\Engine.Protection.cs'; Sha256 = '0A97F3DD78B27F02D9AB0BC45A102245EB8C0F00893D6C1AE87440B16615D374' }
        @{ Path = 'src\Engine.QueueMetrics.cs'; Sha256 = 'BF9B09A70A50F9D60C8E1335BB6E27226AE529EF36578106B1480E5568F39333' }
        @{ Path = 'src\Engine.Report.cs'; Sha256 = '00F5AB79F78165E4122552E96A8865154DBF82899BAAF6A724C803BDDC8224E8' }
        @{ Path = 'src\Engine.ReportDevices.cs'; Sha256 = '283ECA3C084962F98959A809A155A40DD83A544E7B33BB74763A8BC9A0A7E966' }
        @{ Path = 'src\Engine.ReportExecution.cs'; Sha256 = '638C1921D4DCF054DCDED4162675C96E5DCFC12F0DC76C2C9F1313BB040AF3AD' }
        @{ Path = 'src\Engine.ReportHealth.cs'; Sha256 = 'E3537979E1EC5E442C264CF31113DDEEEBAB7DA6A5FA12B83410057EBCDDD8A2' }
        @{ Path = 'src\Engine.ReportHtml.cs'; Sha256 = '7517075EA1A1B6E088B7045B417F752A75EE97FB6DC18CE497CD03CD8EDA63D6' }
        @{ Path = 'src\Engine.ReportMailStatistics.cs'; Sha256 = '0F8CE70D0F08ED54DD42FECDBED505C231061E03EB5CFBB2E2775F4E8D342D19' }
        @{ Path = 'src\Engine.ReportOnboarding.cs'; Sha256 = '0C825A60D3AB5AF63D9E793D2C2331854CD0C5CCD709121B4B5D8722B588E13D' }
        @{ Path = 'src\Engine.ReportQueues.cs'; Sha256 = '7EDD4A403CD5E87E46A13A3C2D11684A7ADEFD41ABEB908B1126B3084339528F' }
        @{ Path = 'src\Engine.ReportRoute.cs'; Sha256 = 'C3BF5148B17922B4ABF7EF6BA4FD0FE043CFFC6790251845B4614B9E39C9F002' }
        @{ Path = 'src\Engine.ReportRows.cs'; Sha256 = 'B0A31DFE871E4D05085C5FA2628C76C271A9843944FCD82DF150EDF14DE19753' }
        @{ Path = 'src\Engine.ReportSessions.cs'; Sha256 = 'B9D9004850988BDB52CFA3D219871D333C26DA70C6AB4B430518E31642908D4A' }
        @{ Path = 'src\Engine.ReportTranscripts.cs'; Sha256 = 'DAD7C2B5C76E33119DB176674BFD066AA13B9704D95871630805257ED5DEEB65' }
        @{ Path = 'src\Engine.ResultModel.cs'; Sha256 = '0B1BA1F0A8715E1B00EF4C28C94F2167D94FCB80CCA6B244DC9C6CF1C38891DE' }
        @{ Path = 'src\Engine.Schema14.cs'; Sha256 = 'DE5ACD2561B8B59F217B5628C4F9FAC72BE5B5C5FA46BFA3970B7DA64FBB835D' }
        @{ Path = 'src\Engine.Schema15.cs'; Sha256 = '9064C59E68809CC2E95D69116EA5D3A27F47A65555301D4F6FB91395846029C2' }
        @{ Path = 'src\Engine.Serve.cs'; Sha256 = '07009196781979FBCF6F2078DBDFC8FCADF44E8581569DEC6069B3C8A49E4E73' }
        @{ Path = 'src\Engine.ServeAggregates.cs'; Sha256 = 'A63B6EA5F2AD28D97C5A615C33515C8CEDA116E776C42AA7B9EFDC1183A2CA0E' }
        @{ Path = 'src\Engine.ServeBrowser.cs'; Sha256 = 'EB30784A05FF0A55875C2BEE93BD11E4541E547322EA4F7118380611B3D50262' }
        @{ Path = 'src\Engine.ServeDevices.cs'; Sha256 = '6A6E378092CA5448F4C9836B7C55339B69A4F0F699ADF30FF0A2F6DD85BE9501' }
        @{ Path = 'src\Engine.ServeDiagnostics.cs'; Sha256 = '8987091D9C4340EAB67D1CE56D5067262787B385C92677FECBA3DBFA29C538BA' }
        @{ Path = 'src\Engine.ServeFilterExpression.cs'; Sha256 = 'B10592C42B1176A1D687367C8E295E74B4D0E66F1C74934480A22D370F3F3CF1' }
        @{ Path = 'src\Engine.ServeQuery.cs'; Sha256 = 'E5CE96B959610B33EE5F1E0488752432BC753DF054CF6A222BCF11DE9245C5DA' }
        @{ Path = 'src\Engine.ServeQueues.cs'; Sha256 = '8A94689E2830CBBF4C3ADA661875EA1937E2B2EA1924B3D33573A36B79112A44' }
        @{ Path = 'src\Engine.ServeRollup.cs'; Sha256 = '39DC6A642440992C56CC1021D69A0837F3CED6273F1AA0545741D2EF9038C5E2' }
        @{ Path = 'src\Engine.ServeScan.cs'; Sha256 = '84AF96CCBA41AFF2691C8B87359B8680051619A219127077058EC4E203EB1B48' }
        @{ Path = 'src\Engine.ServeStatistics.cs'; Sha256 = '912568E061DB88E8208C8E4485D884E8E54ED8233B3B46BC98D89020ED6B2EDB' }
        @{ Path = 'src\Engine.ServeUsage.cs'; Sha256 = '127138D1B3B0919F0CCDB95FC3F4DB1C09227EF86FF02998007A9C60491ADFB5' }
        @{ Path = 'src\Engine.ServeVerification.cs'; Sha256 = '6D50DE86B283C8D513485DA654EDC54C1709FDCDFFE76ADA197589A4DC6DF087' }
        @{ Path = 'src\Engine.Sessions.cs'; Sha256 = '57D9C5FC6855E0E6D7BA8947A6B6E9778B980B8C8DF5D860A182E67165195669' }
        @{ Path = 'src\Engine.SmtpAuth.cs'; Sha256 = '188F5951C22A5E073CE47D401E954DEDA91BD118E9C1164D0E9264ADC6792A7C' }
        @{ Path = 'src\Engine.SmtpClients.cs'; Sha256 = '007BDE84010BF928B3D31DA6A179674A0A8C060C022511BCBB35365D43194A47' }
        @{ Path = 'src\Engine.Store.cs'; Sha256 = '91D9EA9B701BCBB3EA107A3FC51CEA57E683EFE2FDA4D0E2C1BADC26309929B6' }
        @{ Path = 'src\Engine.Text.cs'; Sha256 = '5412AE4E011A70A00A5763E56F4128DCF49BA25569F01C704EDA828346F14198' }
        @{ Path = 'src\Engine.ViewClientAccess.cs'; Sha256 = '9877FABBDCA9F014569A038A8442A014DC55C64DE3815104B34B9D62BEED022B' }
        @{ Path = 'src\Engine.ViewDecommission.cs'; Sha256 = 'CC8793BE2BCC6BA9CBBA5473BE3635641A29E9A351F4B95D55B12181BC9DE1CC' }
        @{ Path = 'src\Engine.ViewHealth.cs'; Sha256 = '5DCE79D8A46603AFF5CE61C7F9B56E143C0A3A4BBC5305F59374E7E995E09F54' }
        @{ Path = 'src\Engine.ViewMailFlow.cs'; Sha256 = 'D3E6A4BE2C2B900B1977693CEFD67F3E7AB066A56190D6DA0B0ACC718E8075E8' }
        @{ Path = 'src\Engine.ViewSummary.cs'; Sha256 = 'D2A956154C272D83F510883FCFE937B0DDA4F9DF222798B204D7A8E5C459B979' }
        @{ Path = 'src\Engine.ViewUsage.cs'; Sha256 = 'EAA55CA3F87C952E8E7CFF16FD9D8AF17B20338AE75B9D2B217FD4B1CC5B2B16' }
        @{ Path = 'src\Engine.Vocabulary.cs'; Sha256 = 'C260680182F6B6213142D88B5E966065FC0B33B8CBF4B41323795C1A2C046A9A' }
        @{ Path = 'src\Engine.ZoneMapper.cs'; Sha256 = 'DAFA7D81F5E15C1AA9A1A17463E0C75ED6E93C9968321245BB50499C56EB013D' }
        @{ Path = 'src\Get-ExlExchangeSettings.ps1'; Sha256 = '779CD26A07ACB04D3F1B16E63DE801502C8268A332CA1F1FA2BFE0C023C0E4CF' }
        @{ Path = 'src\Setup.Config.ps1'; Sha256 = '5C6E3E87402C749C04F457D51FB64EE2C3A0A89859BF9D11197DD87E8ADB8903' }
        @{ Path = 'src\Setup.Gui.ps1'; Sha256 = 'EDE553D9FA45CF1FA2472633F168AFC72807E8C21E7445B88FB7085CD32FAF4F' }
        @{ Path = 'src\Setup.Model.ps1'; Sha256 = 'FE3102D31DDE86CD440CF7919E89D2D8ED00D2B7F66CAA3D9055FD079BA32883' }
        @{ Path = 'src\Storage.Audit.cs'; Sha256 = 'E4A0EFE76A64BF284146425C98229C0FFAACCE01E32A1F88753C486F9D4FC854' }
        @{ Path = 'src\Storage.Cli.cs'; Sha256 = 'FE26A3DB384D8485FA5BBA2CFB155AB1A4D6BD42F7D9663875B9808DA4FCDF2C' }
        @{ Path = 'src\Storage.Fingerprint.cs'; Sha256 = '0BA343373356AC91596770FC572EA917968C6CB5DA188E75E985117255A27087' }
        @{ Path = 'src\Storage.Integrity.cs'; Sha256 = '47E6B13C66204793B369F8B83F55CF9D1CF7B702EE1DE6022737FB4FF4786971' }
        @{ Path = 'src\Storage.LegacyRollup.cs'; Sha256 = '0E527E177F08D9984D70B3007C1F447CC5D25E950376549887031518FA3BD7FC' }
        @{ Path = 'src\Storage.Maintenance.cs'; Sha256 = '3CD412DF5DCBAEF914F8DF43AE2C30D855518FB357DB724E33D3DE940B92F283' }
        @{ Path = 'src\Storage.RollupVerification.cs'; Sha256 = '18E385A0A291BF0A39227E1B15FA118ABFEE07C132BFB6C81477D4992E7930B9' }
        @{ Path = 'src\Storage.Safety.cs'; Sha256 = '18944F85430A208F2E99B44C52D90D280B0A965D2B97373A7DA47551B0D78EB4' }
        @{ Path = 'src\Storage.Schema14Verification.cs'; Sha256 = '68E0F79767FC19D72644BAD997DB6B33977DB5E2C5B114C9E245F95FE990B402' }
        @{ Path = 'src\Storage.Schema15Verification.cs'; Sha256 = 'ACACB01C700A2D6585B0A13E7FFD1AC63393A9B5D5390890250F88208189C84C' }
        @{ Path = 'src\Test-PackageIntegrity.ps1'; Sha256 = '3B67CD68C1802ED761AFD29A4885306D57E4129F732358FBBB6D686FBEB02FE2' }
        @{ Path = 'Start-Portal.cmd'; Sha256 = '4037C36B29A73D60B3004C61BEC04A5AA44285F9DA3DEB344CCB03691D1E9D37' }
        @{ Path = 'Start-Setup.cmd'; Sha256 = '6A97360BDD605F5F48971F978373175086E30540B6C164405F3F9C836BD0C40B' }
        @{ Path = 'Start-Setup.ps1'; Sha256 = 'AFD03C976026B59A1E757BDDB333F1029A621085DE9FD5A499371DEAC7707A7B' }
        @{ Path = 'templates\Report.help.json'; Sha256 = 'FB5E35D448B1163B039084213CA923730723CF37FE3264330611EC6799AB13C4' }
        @{ Path = 'templates\Report.module.chronology.js'; Sha256 = 'D5008F9B4B1A290A57D69E38DCA6A9539F33FA08BC5287F89438F62E407611F5' }
        @{ Path = 'templates\Report.module.clientaccess.js'; Sha256 = 'BBF66762D12EF2187F2B9AB1B2EC4867E9FEA03F64594BE86A4C7E1FB31608AA' }
        @{ Path = 'templates\Report.module.decommission.js'; Sha256 = '82D63690D7575552CA569FFD5CCFDF6AF0C1A914F50FA5849BBC7245BFCA0E86' }
        @{ Path = 'templates\Report.module.devices.js'; Sha256 = '52E920F03A5B52217B24FFDD95C5783EAF9F271903369175F98DFC6C55AB7E77' }
        @{ Path = 'templates\Report.module.health.js'; Sha256 = '0DB31713F9B4402CFF00D519BB831713B12956E7D417C8383F87B3E46C31B37D' }
        @{ Path = 'templates\Report.module.mailflow.js'; Sha256 = 'FFD49EE8212678C42992486C4CC86666B2213FAE1284036B6F60F725EE6D5F43' }
        @{ Path = 'templates\Report.module.mailstats.js'; Sha256 = '2222136EF4669B25F7325159EFE89C5A3D20DC32AA00322CBD5F7317E038D627' }
        @{ Path = 'templates\Report.module.messages.js'; Sha256 = 'B9DCD507F33D5D96998E1C94327AA41C7A84914461CDB798DB94B92D804FACAF' }
        @{ Path = 'templates\Report.module.onboarding.js'; Sha256 = '596BD0499E43E6D25531473CAA1978F518810E31FE8F216FE9F56871827514E6' }
        @{ Path = 'templates\Report.module.queues.js'; Sha256 = '3C845B0857899D24224E72A2CA1F1070FE5464140CC5E68AF4EF7C8E26373519' }
        @{ Path = 'templates\Report.module.usage.js'; Sha256 = 'C92531619E89394B18DDE0ADEEA20FCFB63DF696606DC81AD16526A226449650' }
        @{ Path = 'templates\Report.module.views.js'; Sha256 = '8782CD103C0DB6E7799240FB8158C6B3BF493A5384FEF6FA003433EFDAA9D2C2' }
        @{ Path = 'templates\Report.reasons.json'; Sha256 = '2A720F4283095C29A20591E3A49EE15AD481A10C801086BA5D357C987DE76C4C' }
        @{ Path = 'templates\Report.template.html'; Sha256 = 'B77AFA2DD3362532518D5E4CA2667C6A47B10BB15BC5443D092C89100F303A41' }
        @{ Path = 'templates\Report.template.js'; Sha256 = 'E04AB9B2F50607195AAC300594FD915FFAA209F16D80BC3AE07895D96555143D' }
        @{ Path = 'templates\Setup.Gui.xaml'; Sha256 = 'AE4B962E798F5F2A114F3F3AE44CE1298456A8BC7F6A1293693F3A2BFE80E2AA' }
        @{ Path = 'THIRD-PARTY-NOTICES.md'; Sha256 = 'F8410EB0B1A0F06C258A8CB8B5629D81E8E1441F63D74D189FC84BFF56079C3C' }
    )
    DistributionFiles = @(
        @{ Path = 'powershell\Accessibility.dll'; Sha256 = '29A236139E7FE9E35591D9B488328C741A3546868A998D2470C9469F367EBDE8' }
        @{ Path = 'powershell\build.manifest'; Sha256 = '07368749F01394E1FF712194D4732A7691699DA25E17C0EB445688784E605F2E' }
        @{ Path = 'powershell\build.manifest.sig'; Sha256 = '2025D032FBC003EDFBC8B4C39EE57964E9A4BB9CB100346E5CDB8CE224423E5B' }
        @{ Path = 'powershell\clretwrc.dll'; Sha256 = 'EE28ACF8E79463616D2F12FBD4C21C8372901C3CFD1FD06CFF89546FE4B40F14' }
        @{ Path = 'powershell\clrgc.dll'; Sha256 = '9E89D7556B870D2C52A8DE48A2674574226FE02A118399A4E905EEADC16A6134' }
        @{ Path = 'powershell\clrgcexp.dll'; Sha256 = 'DDCDB4E27B584C10FFBC7F56DE48F4B0A48D2A477F6FE0C6E991328FA8D3735B' }
        @{ Path = 'powershell\clrjit.dll'; Sha256 = '3FB61E948095C5CAE6E3E11BD9B726E20D98ECECC87CB516F48BF56BE321595E' }
        @{ Path = 'powershell\coreclr.dll'; Sha256 = '606465533979071E8A38855CA5A7CB581DD02C810B77879857920250B063AC7B' }
        @{ Path = 'powershell\createdump.exe'; Sha256 = '779AD31342A01500CE32560551286FD00B8A04778FE2E3867763CE7367E9DB5D' }
        @{ Path = 'powershell\D3DCompiler_47_cor3.dll'; Sha256 = 'C218BCF3BC39B29678816053FE9AD9F9F0DBE3C612599407A5EE2D41184708E5' }
        @{ Path = 'powershell\DirectWriteForwarder.dll'; Sha256 = '17F7BE7D3C64C2C6AA5501FDD7470975B7D1E231FAD9CA8978FD15CB2C2153D9' }
        @{ Path = 'powershell\en-US\default.help.txt'; Sha256 = '5AD33AD117ECD78AD5E84AD745E69D45E6A6A10E68A0C7333C2CE95E102FD602' }
        @{ Path = 'powershell\getfilesiginforedist.dll'; Sha256 = '153EEFB2EAFA8B2B909854CC1F941350EFB1170E179A299DE8836B8EC5CE6A7A' }
        @{ Path = 'powershell\getfilesiginforedistwrapper.dll'; Sha256 = 'A24FE5428003C8A8863D40DD2D7DA903B2794AAF47CFC805960BB8D5B5EE3746' }
        @{ Path = 'powershell\hostfxr.dll'; Sha256 = 'BE21F1CB81F19454F7E5F5D599E69BC240E8087E3C527A453B2CAF2AF96814D2' }
        @{ Path = 'powershell\hostpolicy.dll'; Sha256 = '8ED8431EEC0D2F299AF81AD2A61F46AC8A2F6FD2EA6506AD8117CB2CFF250797' }
        @{ Path = 'powershell\Humanizer.dll'; Sha256 = 'BFE962ACC1A871295B2E59D621059C8BF2EDB66E9630A1C5E8C63153546335CE' }
        @{ Path = 'powershell\ijwhost.dll'; Sha256 = 'C8AFE2135389D5DEC5DBBD1BD96C8ED2F543631D48090D15BD2FDBCFDD1F282F' }
        @{ Path = 'powershell\Install-PowerShellRemoting.ps1'; Sha256 = '52B54718E1002CE88E49AE7BE0632E747B053F0EDB72E830E12230B412D0AE08' }
        @{ Path = 'powershell\InstallPSCorePolicyDefinitions.ps1'; Sha256 = 'C3FC7A97427CA005C69CAA9D5BBDA7CCA39047D99C38F3A12454254D8443C368' }
        @{ Path = 'powershell\Json.More.dll'; Sha256 = '78B3624CF12F8C4AC00B8D822326F43AFE460E10192858EBB6A28CD6A33C579B' }
        @{ Path = 'powershell\JsonPointer.Net.dll'; Sha256 = 'E3640158B979E0CD4651552D5956148FD4CCF0DEB40D2102369737E19B3E062C' }
        @{ Path = 'powershell\JsonSchema.Net.dll'; Sha256 = '86FDEAFCFB8489E83575A5BD03586266915496E4B5666DA3605E0AD9B7BD3C87' }
        @{ Path = 'powershell\LICENSE.txt'; Sha256 = '296604F12546653ED97726DC5FC2F3945D4CCA1F07ABD2589F531647177B06FC' }
        @{ Path = 'powershell\Markdig.Signed.dll'; Sha256 = '6D8DE5BF42AB478E8E7B1E4D38085DFB6CA83434AFDBA8BCC102DD4F14859C40' }
        @{ Path = 'powershell\Microsoft.ApplicationInsights.dll'; Sha256 = '71557E2B3873106CEE37586C70A64EC8DC4C3D4A2982E3DC73F9CC9930E24D5E' }
        @{ Path = 'powershell\Microsoft.Bcl.AsyncInterfaces.dll'; Sha256 = '0A1D14114C983DC2B336D90E3C8AC29065265638F60272A8440E7844C3CA3174' }
        @{ Path = 'powershell\Microsoft.CodeAnalysis.CSharp.dll'; Sha256 = '8849F5576BDD587CB142C85E88123A24E4FACFC83290CC7E49C28F941288D8D6' }
        @{ Path = 'powershell\Microsoft.CodeAnalysis.dll'; Sha256 = 'EB9D986835B6F50561E89C128F68FBD35CDAC83FEA3F2988DA12B38DB31D09B6' }
        @{ Path = 'powershell\Microsoft.CSharp.dll'; Sha256 = '425E9E52223AB86D725D6C9B9D6EB68F86B20854F8CAB88FF3D4E2E1E3B79ED5' }
        @{ Path = 'powershell\Microsoft.Extensions.Caching.Abstractions.dll'; Sha256 = 'B1DF96E0E22CBAF98C3DC333F5CB33E6D6785D85980331C6B1611E5806803873' }
        @{ Path = 'powershell\Microsoft.Extensions.Configuration.Abstractions.dll'; Sha256 = 'BF7779E4EE9B7F703C325BDC0FD612D733099664BEE3F1475BFE653D5221392A' }
        @{ Path = 'powershell\Microsoft.Extensions.DependencyInjection.Abstractions.dll'; Sha256 = '683A9A89B52EDDD3591BAE90A9B029EBE45D70C6942E0DB3FA70E16E441367D3' }
        @{ Path = 'powershell\Microsoft.Extensions.Diagnostics.Abstractions.dll'; Sha256 = '1CEE5F501BB2845F30529CC3C039D070199043E65EE30605562C32079A4AEC9C' }
        @{ Path = 'powershell\Microsoft.Extensions.FileProviders.Abstractions.dll'; Sha256 = '390EC9C93BB50062E2B05AF9F79E8CA193546A2A68B5D0C9DB168A47A2578F6F' }
        @{ Path = 'powershell\Microsoft.Extensions.Hosting.Abstractions.dll'; Sha256 = '1AC8DC53F6DD0917776567D160A5B02668B6BF10C6914E3DB75F650C386328DB' }
        @{ Path = 'powershell\Microsoft.Extensions.Logging.Abstractions.dll'; Sha256 = 'AB908044CFF27B54E0CEE8975B5B22083A9434FF6BAEB69320EE80C9313AFE1C' }
        @{ Path = 'powershell\Microsoft.Extensions.ObjectPool.dll'; Sha256 = '9546B13F65A52086CE30A850DEB4A1B8FA6C4D6E746BBC307CB3095875B0EA45' }
        @{ Path = 'powershell\Microsoft.Extensions.Options.dll'; Sha256 = '3459674ACB392DEEA4B1EA13335FC48EE4641B342CD63EE141878D0FD47CFA49' }
        @{ Path = 'powershell\Microsoft.Extensions.Primitives.dll'; Sha256 = '9F55105142F3B471A388FA35417AFD8701BA4F2678A350E2742F809AE3D41546' }
        @{ Path = 'powershell\Microsoft.Management.Infrastructure.CimCmdlets.dll'; Sha256 = 'B7C3187A68597A69286729C42D5287E036991AD2C272C828A2C7ABC9CFBE48F9' }
        @{ Path = 'powershell\microsoft.management.infrastructure.dll'; Sha256 = 'B6827402F72D03AEB3912E2219CC76266614C8776309D99C3AB2E36E32939B3A' }
        @{ Path = 'powershell\microsoft.management.infrastructure.native.dll'; Sha256 = 'AB09E14B7E91B56E2BAC7F25431C2AFCA20A4CFD1E8C5C5830F5F8B6B1C26828' }
        @{ Path = 'powershell\microsoft.management.infrastructure.native.unmanaged.dll'; Sha256 = '9BEE4E35576355156F00E2E47EF57AA2C8CA64390C112F083A772F2219026293' }
        @{ Path = 'powershell\Microsoft.PowerShell.Commands.Diagnostics.dll'; Sha256 = '2737F46F1901EED5A9C40EB9814BAF57C2706AA8392A3397EC3B1617959D2F7B' }
        @{ Path = 'powershell\Microsoft.PowerShell.Commands.Management.dll'; Sha256 = '98606187B3A4A61C34603C869933241EC88731196E78E76E38D49388DAB74F7D' }
        @{ Path = 'powershell\Microsoft.PowerShell.Commands.Utility.dll'; Sha256 = '3BAFE535F394213A451ABBC37499D80FDF0530C762CAE50147EAFE114F9EF569' }
        @{ Path = 'powershell\Microsoft.PowerShell.ConsoleHost.dll'; Sha256 = '97EE95E319B28F7A977AC9E83137687285935810C8E196E4E3B07136856337CA' }
        @{ Path = 'powershell\Microsoft.PowerShell.CoreCLR.Eventing.dll'; Sha256 = '94C9EBC6629DA64F31EDEF0ED690CAC1222130EDCEDF6BD47CB8EAC757AB075F' }
        @{ Path = 'powershell\Microsoft.PowerShell.GraphicalHost.dll'; Sha256 = 'B2230F9EC2BC00BCB667A5F0D84C5193BACCE2769C99419EF4519A86CA8FDAD1' }
        @{ Path = 'powershell\Microsoft.PowerShell.GraphicalHost.dll.config'; Sha256 = '04EF1B37822130AE6AC35D2CA9CB5224C87FBEB3AD2B0C48F953C87B083CC26C' }
        @{ Path = 'powershell\Microsoft.PowerShell.MarkdownRender.dll'; Sha256 = '362E5EF41521195B7A1745D1B3DE1C8BE0A0081598B46AC5D15FDC89F9B5457D' }
        @{ Path = 'powershell\Microsoft.PowerShell.SDK.dll'; Sha256 = '46C0931401F88FC7A60C0377EFE33C12716972A0FE21DEB5EC90DD922EA61715' }
        @{ Path = 'powershell\Microsoft.PowerShell.Security.dll'; Sha256 = 'CA055B7CA6098BD21D5B3C3BC4A37CB802200724C652B59B275778C290796204' }
        @{ Path = 'powershell\Microsoft.VisualBasic.Core.dll'; Sha256 = 'F1560D4AF48291281F4C982B749FC70A26730DC769096644BDF7DD259D732334' }
        @{ Path = 'powershell\Microsoft.VisualBasic.dll'; Sha256 = 'CF8FCFA571179CC403C35F7E8BC79FCA7E94EDD04BB13A3BA2D5E952637AA451' }
        @{ Path = 'powershell\Microsoft.VisualBasic.Forms.dll'; Sha256 = 'CF68A78514109A49C2BEEAFEB63D09596F5DDB257C62A7A87E37C94ACD84271A' }
        @{ Path = 'powershell\Microsoft.Win32.Primitives.dll'; Sha256 = 'ECEA026C71153B926A18178B27C4AE20D437A842D4B49A181E552ECBB519698D' }
        @{ Path = 'powershell\Microsoft.Win32.Registry.AccessControl.dll'; Sha256 = '56660301A134EB329EB49BFDBA505B8B64AA47D2AB74480899C57F7FC2197C31' }
        @{ Path = 'powershell\Microsoft.Win32.Registry.dll'; Sha256 = 'A2BD5B220D242913846DAD95077C29B362AE63E7C2A0E141273C4A59642CDD07' }
        @{ Path = 'powershell\Microsoft.Win32.SystemEvents.dll'; Sha256 = 'C7127F8F26FC7FE38877E26DF8FFE87757DD0D2CB7911F5D4639C7A9C1394951' }
        @{ Path = 'powershell\Microsoft.WSMan.Management.dll'; Sha256 = '6DAC819D4F2BFC75F2A80301C5AFD87E6094A9E3D5D33A7FE5938EA7475F2E53' }
        @{ Path = 'powershell\Microsoft.WSMan.Runtime.dll'; Sha256 = '45F383BE3061E1E2DE98FC19E03C45FA7C6135567A6F122D0FAC1A609EF50B2E' }
        @{ Path = 'powershell\Modules\CimCmdlets\CimCmdlets.psd1'; Sha256 = '66A32DF6CCB3E29CA77C20BFE64AA89D497B7780C6A8CC1B5A74DB2B5257E94E' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\.signature.p7s'; Sha256 = 'E50478CEB34D18FD56CA7E0BDF15C834496BB9A205BCA52807766A69C975FD63' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\en-US\ArchiveResources.psd1'; Sha256 = '3C0955F619DD11873D5BDA857CAFD808FFB03D98D58D43B36735DCEF4661832B' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\Microsoft.PowerShell.Archive.psd1'; Sha256 = 'B18D43C59CB0150ED5F6B881E257420A869DFF4CE57A8AE545D75C7B1F4AFEBF' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Archive\Microsoft.PowerShell.Archive.psm1'; Sha256 = 'CD074C5FAA453A282E8B046967B90ADE769B2575CF46CCE6DB4659AC29198C27' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\Diagnostics.format.ps1xml'; Sha256 = 'E011D4850B47C8768D7517BD22F3D6A1791FD3ABF548D02ADFE56A5B2C107F5A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\Event.format.ps1xml'; Sha256 = '8D8A27BFC7A0DF95FD9DB594474AD36648C5AD583904AD0A192B251ADEB938B3' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\GetEvent.types.ps1xml'; Sha256 = 'C15B126FD31EB4028A77194D162050092D6117D9E286B517E99D729EA06902F1' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Diagnostics\Microsoft.PowerShell.Diagnostics.psd1'; Sha256 = 'BA708775EB6EB965E774D863833E6A01C7E4FB5BF252EB136C8BEA1BE6A7D2D6' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Host\Microsoft.PowerShell.Host.psd1'; Sha256 = '9743D1D1773043DA6B1DF8454A6B45482787DEE4093FD431A274A7D7974395D3' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Management\Microsoft.PowerShell.Management.psd1'; Sha256 = 'A62E1AFED7CF8B5D1C871D5971BF7FE38E0A6ADCA07F83B7CBAD0C921B0D197C' }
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
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\Newtonsoft.Json.dll'; Sha256 = 'F9D61A0B35473038A0098535673705FCB2E80EFBD6EFD15E492559CE5231BE5B' }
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
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Collections.Immutable.dll'; Sha256 = '206EA8FADB2D1C4ABC03E2AF784962E81A1E27588559C392866B859D9782C678' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Diagnostics.DiagnosticSource.dll'; Sha256 = '13CA81EF43A562D30985230811FA1A2904BFD16385FC2714E6FA79FD93F4B93F' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Formats.Asn1.dll'; Sha256 = 'FF46923107916D1063F5D4AA16417ED379826E5652D1ABC59DA7D9DD8A0611EE' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.IO.FileSystem.AccessControl.dll'; Sha256 = 'E6026501AD4056FF2F1655B0AFDFE8923BC6E8FBAD67E1E9EF56E3002F49FBB9' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.IO.Pipelines.dll'; Sha256 = '7B4F55A2AC3615EFD3B3A5BB331ABBA30A994512A2DF03A18CE7E39170EDA0DD' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Memory.Data.dll'; Sha256 = '6773596027E32743CEA03276EC8F1A6A362CE50AE0CD550777C0E5399636DC28' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Memory.dll'; Sha256 = 'D5E8E4866F9CFA66F7765660F84B210198893E55335487AFE5EBDA342C0E913D' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.PSResourceGet\dependencies\System.Numerics.Vectors.dll'; Sha256 = '03AC4369089210007A41E986E219CAD4A40C1F2115F2A49F8F9FFFC553AE4730' }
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
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1'; Sha256 = 'FCCD6FB9E7A9FD7D9C52610A0419AFE90FF0A20383BA9FBE903E0CDB04141228' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Security\Security.types.ps1xml'; Sha256 = 'E4F12C5F21D27B7119528494E0E56145D3587700447D6DE92A33844483DD82E0' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\.signature.p7s'; Sha256 = '3DB2F058A8F27F3E7BE0E22E8258944F9A6412A379DFFC66F99F3E592899DEC4' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\en-us\Microsoft.PowerShell.ThreadJob.dll-Help.xml'; Sha256 = '6E5AA422BFDE0133D9FC12CAB32C404557CA7CDDDA1FF888BF69395595928003' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\LICENSE'; Sha256 = '296604F12546653ED97726DC5FC2F3945D4CCA1F07ABD2589F531647177B06FC' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\Microsoft.PowerShell.ThreadJob.dll'; Sha256 = 'F89AB468EC1329474288FB0FAAD81600005BE3DA88DC2B8A2631CFBDD64F394A' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\Microsoft.PowerShell.ThreadJob.psd1'; Sha256 = '4E9CB7A6D8A94560F0025B807162BAAA9C4A6AF4254D3FA7E71B23E0DCC1FB25' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.ThreadJob\ThirdPartyNotices.txt'; Sha256 = '296FF3E4A93BC8C20CA5C20D0E1A70B8C4622FADF0351A37845A63ED52585279' }
        @{ Path = 'powershell\Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1'; Sha256 = 'A9DB4577EA102FA1B0DC054F1741880D214094DAB17885FF4819AE913585AFF6' }
        @{ Path = 'powershell\Modules\Microsoft.WSMan.Management\Microsoft.WSMan.Management.psd1'; Sha256 = 'CFBE5EC2FFEFC3572FA5DDE351C8279405D8EF1A4575FC5EDA5321F0C7BB4026' }
        @{ Path = 'powershell\Modules\Microsoft.WSMan.Management\WSMan.format.ps1xml'; Sha256 = '3C420446FD0DFE74487647891A41B83D3AB023CBE650229AF9AA6EA842D7CA52' }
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
        @{ Path = 'powershell\Modules\PowerShellGet\.signature.p7s'; Sha256 = '494A77DF86BDC3D9C640230E05245DD6A3D3F491BF90E0A53CD3E022CBA8A17A' }
        @{ Path = 'powershell\Modules\PowerShellGet\PowerShellGet.psd1'; Sha256 = 'C7A05CA58E6682000DA88FFE6D5316626509104A5AF8454FFB0CD34C48F3161E' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Add-ArgumentCompleter.ps1'; Sha256 = '09AB66592AFBA721B886FE213426F987813A1FC9D7E716B62BBBA18FABB082A0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Compare-PrereleaseVersions.ps1'; Sha256 = '9A0AB3ED3BF083D48F076E8254435C9442F8062993F732692AAA306C29173B52' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Copy-Module.ps1'; Sha256 = '03DBC7D417B530B904786D60C82791E63DA257FCE75BD6576D69EB8350356794' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Copy-ScriptFile.ps1'; Sha256 = '66E903E62847860BCBE9BBA313ACC31BED5E77E61D6A55F04C57E2C8AAEB5387' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\DeSerialize-PSObject.ps1'; Sha256 = 'E0F4E90462DD407046B624A97AE233E4AC14963BC3A5BFD2A802B776E5F1C617' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-AuthenticodePublisher.ps1'; Sha256 = 'CF38D75C8BCBB0F79C74745BCFA8EE987A197E7B9F7E8BAF468A51C6E83050BF' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-AvailableRoleCapabilityName.ps1'; Sha256 = '840F221CB3C74126BD904C5193468D33CEB8AFBF17871D70095CE6837A0A9974' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-AvailableScriptFilePath.ps1'; Sha256 = '7E255A51EBA578F41C64E7C6A3C24F65F45E2288172F07E8D8B053D76437DE8D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-DynamicParameters.ps1'; Sha256 = 'ADCF38CEEC67DCBA5FCD8A861250FB08746C92CEA48FBF739495003A19F4FE02' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-EntityName.ps1'; Sha256 = 'AC8961CDD47DD1F65ED54D5BF5E32388BC068CC4A8CB42E7E41DCDFDF2C8A085' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-EnvironmentVariable.ps1'; Sha256 = '2A8968040AE688D2AE84E697CC9CD70BAC4110B57C30253FA1F09C8B30D9057F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-EscapedString.ps1'; Sha256 = '734A23A31EE947D788F74873E1FA62D8CC2F8540335F52A7C5075F1185D7E27F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ExportedDscResources.ps1'; Sha256 = 'AFD4F43E48DAD1690D5363380924DBD50E458803952220AE83116AF9A2282CAC' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ExternalModuleDependencies.ps1'; Sha256 = 'D072AEBE0CA8D1C6312150F2310C408F4F81CDA8595852A5BFEBBF24C5051B9A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-First.ps1'; Sha256 = 'AE4BE81A4117ECE7BBFAC86ADC673EA29B1B2B9DD12CE3F6FEE4144D1C2AD37D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-Hash.ps1'; Sha256 = '602749DE92737D519C027E8F2B399665CCA24D75570DF4BA1D96E17B2100B708' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstallationScope.ps1'; Sha256 = 'B5A4E9EC896F0297F71DDC14BCD2D3BE085061F708E793D08A04AC53CFA78C9A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledModuleAuthenticodeSignature.ps1'; Sha256 = '8E34E5E81BCFB818E3B05102D4DBB2E823A8E531D369E657D3AB67B83500A46F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledModuleDetails.ps1'; Sha256 = '9337446078BC981F24C0435AF7B955004203C326F1C796C973D159DA0C53873F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledScriptDetails.ps1'; Sha256 = '15264FA817C0EFE89CB8F407E7271A932986A1AD2FF81717EAAEEC2E895C1BB0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-InstalledScriptFilePath.ps1'; Sha256 = 'FE5E829F51471C837D2B9DC5133401BAAB9EFA0AE370CFCDD9EA5EEF94483D26' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-LocationString.ps1'; Sha256 = '0FF5124343A46010287621CBE8068D5631E80DB55F66066E902DCC93B109059F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ManifestHashTable.ps1'; Sha256 = '9C43037E387948A90B61993D6A89B4612B7CB77877B5FF0FCE69243EC7A418EA' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ModuleDependencies.ps1'; Sha256 = 'AB8EA8149DF389CEBF36B03FC3C230A3500708F1AE65FE397D71A8BBFBF8A3BC' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-NormalizedVersionString.ps1'; Sha256 = '0F0B9C4226E531C340B237F935A2F695B09772062CA866EBB682904CF83CA193' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-OrderedPSScriptInfoObject.ps1'; Sha256 = '121A4432B89A538C6C445A04290AA250BEF104860ADC6D8DB0B93DEE2AC8E38D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PackageManagementProviderName.ps1'; Sha256 = 'ACB18D328AE9B52FC5311A75A1A2F5416062DAD1A70E08A157998EDBD02473C7' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ParametersHashtable.ps1'; Sha256 = '0759C44AF8BA1C11DFDEE2EA8A192B15768926F503A81ED59BF093CE2F034D5B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PrivateData.ps1'; Sha256 = '0B15895F0173F9EC65CB8D0B2C09F6A77124CBA75D32744555D1615D465B508B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ProviderName.ps1'; Sha256 = '5BA468DC3E0B29EAAE018BF9F41DD51F09A3746ED232210550D48292ACDB9C37' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PSScriptInfoString.ps1'; Sha256 = 'A0B3BA7F1FA09C6B813945797CDA0B7248148A2E37B5DE07F9462B8180EF83B6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-PublishLocation.ps1'; Sha256 = '01A3AB67EE7364CD43ED71D0EFBA403AA16F7E6211B314FC6AA3B4FCC0556CE9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-RequiresString.ps1'; Sha256 = '39AD6A979854FF53EFEB834A4A80743477789FEEE2BC5EE059CD924404822272' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ScriptCommentHelpInfoString.ps1'; Sha256 = 'A11A671732E5334F06BA6C4288560E5DAD9132927D2EBAEACEC0252B982A8810' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ScriptSourceLocation.ps1'; Sha256 = '9B73D961F4CA9AC45001F2279C621943AE08A9D867F3B86E333E3BDB79326E13' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-SourceLocation.ps1'; Sha256 = '470C3837C31E488E05C83C8F384F7F33BD5D101D89E3ECD3D53FA30178219B00' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-SourceName.ps1'; Sha256 = 'D58414732CDAAFCC70FF703DC892C31F59FF4B8AA372A0F91D9930265EC5C026' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-UrlFromSwid.ps1'; Sha256 = '35BA05495D8F851A738694DF5A9A23636C0BBEABF3B6F57856FFA389802697E3' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Get-ValidModuleLocation.ps1'; Sha256 = '932561D3A775A7667989F2E7F5E906F2E77A0444376A2F531A1B58014ACEEC77' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\HttpClientApisAvailable.ps1'; Sha256 = 'F82D95FDD38E89D081733CFAB3D67F6D084310173A68707E9DD4E2982412F3CF' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Install-NuGetClientBinaries.ps1'; Sha256 = '4D5F7969BB537860962AC6C1EB5B5AF3A969897B1DDF3E14B16B91FB8F2EBB7C' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Install-PackageUtility.ps1'; Sha256 = '852F3AEBDE5CC3E0ACE7EC3ADB751FA36CA97FB0B60173A6E7FF5B984DDF21D0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Join-PathUtility.ps1'; Sha256 = 'E49639FD73648710BB398B5FFCCAD25E2460966F4E4558D8265A81F50D24DCEF' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Log-ArtifactNotFoundInPSGallery.ps1'; Sha256 = 'E1BD1E76DE7198112C55F321AD660CEB17E0FA87383AF9DD9F035D6B225F41C2' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Log-NonPSGalleryRegistration.ps1'; Sha256 = '948D06DC72C9C8C816D5CACBA5603083CB678CC1272B987B22C9D06A71A79442' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-FastPackageReference.ps1'; Sha256 = '491F129853974F330D5D005A887C99766D131AE2633487F91F2ADB37CDBD7048' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-ModuleSourceFromPackageSource.ps1'; Sha256 = 'FFCCE15B030BC689ABFA0DD417DB401B54A79AE5836975696ED443A452612A43' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-NugetPackage.ps1'; Sha256 = 'F22224A2E49948C0FCC4C0024509852D7078690A3CEB6CF0D3265D1CA1F621AF' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-NuspecFile.ps1'; Sha256 = '6B2CB286EEAA612B6FD604D10DE1568D7D83BD23731E1EF8BFA3EBAA1842357F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-PackageSourceFromModuleSource.ps1'; Sha256 = 'DF18AE9C2C01AA85788F006E544A185E790C79BEE8A90370B045FB9CF7B02B5A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-PSGetItemInfo.ps1'; Sha256 = 'A1A68621ABFB68947FF5F3D9E946C5E582AEC0778DF620958F24BFD70B7E04F6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-PSScriptInfoObject.ps1'; Sha256 = 'CA11B6F7E1EB37B6C40856E3ED31F583EA9EAE6EAC63A36AAE01379D5AE8C2AB' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-SoftwareIdentityFromPackage.ps1'; Sha256 = '2188795AEFF805F3AE6ED1755EF2B1D30A1422428DBB46D9AD15A612478944DD' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\New-SoftwareIdentityFromPSGetItemInfo.ps1'; Sha256 = '35AB858E591D533FA89B265B1ADEC776463EFC19262A22080AC69278BF785290' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Ping-Endpoint.ps1'; Sha256 = '3624C1BAB56EBF6E46A64494A68585DAD891BBD3EF1C1206B6D38B152DF24DE6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Publish-NugetPackage.ps1'; Sha256 = 'EF3E9022BE99AD73C35A1CFAC0A5C58CCE73854F35E07B2F3FFDDF8B998511C9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Publish-PSArtifactUtility.ps1'; Sha256 = '9C658AC648B18AD662FE8A0D447280F811CD65DCB15DAC584B313B8BCB83AAE0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Resolve-Location.ps1'; Sha256 = 'AFC64DB4A3FD34FD87324AD2EB0FF6E83F7D1391C4EE84477AE9DBB98B22303B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Resolve-PathHelper.ps1'; Sha256 = '3016478E1D7779ADA737304DC6680941E60FA6E33641D6D5DF6192D06E496ED6' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Save-ModuleSources.ps1'; Sha256 = '87DADBB11117AAAB041231FC8405E8958883D57C1732C7BD55CC165C172C540C' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Save-PSGetSettings.ps1'; Sha256 = 'B52B706A8E0E210C620FDB0CBE174ED9F570D55A252FF1544B7AD9F44ED2FBCA' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Send-EnvironmentChangeMessage.ps1'; Sha256 = 'C4B3B9ECFB09E2894119B138234D02F66B17C79C32DE8D8963501B0AB52B5132' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-EnvironmentVariable.ps1'; Sha256 = 'F61C5351ED7D3DC72B02DD1E30051B82F43A19D896A9A276DD292FD704F7EF58' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-InstalledModulesVariable.ps1'; Sha256 = '57D1B2BFD73E25094129AD7BFE43029EB9A4A6ACB9FE4B6D704BC67E70EA5D3B' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-InstalledScriptsVariable.ps1'; Sha256 = '59078CA1FAABC744A034DF8EDBFC6AC953A7B4C91869F78B7901EE6D14949417' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-ModuleSourcesVariable.ps1'; Sha256 = '44BCCE41A1B51639D0EC82B775A96732230355EF4F7836F47993C69F517172F0' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-PSGalleryRepository.ps1'; Sha256 = '84F6E6EFF51CEE5118576D65EA435BA90C61B055390387E0105369B4C5E9DE70' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Set-PSGetSettingsVariable.ps1'; Sha256 = '0BF5BDC3EA7589BD543E095B3A0A9291DF98AF9E945894756C5E6C2D415E6E77' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-EquivalentLocation.ps1'; Sha256 = '131B713680F418C8A96E0A6AC881AE88FD805D308ECDCA62FB27EAE8C6DF41E5' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-FileInUse.ps1'; Sha256 = '1D233CCD9874B7865ED0D347DCA0220134FC9B16B2528A3F85E83F6AA5C4EF85' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ItemPrereleaseVersionRequirements.ps1'; Sha256 = '077E9460560A093692996F31D42B9EE65F383E120CF445CF3AE46374E2A5D68A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-MicrosoftCertificate.ps1'; Sha256 = '85D20CBF956EA8F494D29BFB08F246635AC939E488F4BAFFACB4D81D153273C3' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ModuleInstalled.ps1'; Sha256 = 'E7B80C1A3B656A08048D34DFEDDD99AC4255C37C3B2F5088193BEAF233418E58' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ModuleInUse.ps1'; Sha256 = '685F3610802A933736F57EF3FA572AB914AE3EED63A41E3603459F3476F4CDBB' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ModuleSxSVersionSupport.ps1'; Sha256 = 'CDCDC773759FBD836D487C161F2E51304D46CD73C5469D0AB4317F98B3CDEE30' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-RunningAsElevated.ps1'; Sha256 = 'AD7E53026265D3A3E4A448317A21793B780071F4A9CE252A494D31BD8D0A7242' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ScriptInstalled.ps1'; Sha256 = '3F028D027F6525D50A94B2CC159B06D480FF340B5E25F7B922668BCCDDC61D3C' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-ValidManifestModule.ps1'; Sha256 = 'C83594E079E390A64E4746B1EB9099E33901E5E0524825504E9F40087C1D3F6D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-WebUri.ps1'; Sha256 = '88D8CEE8E5356CE682A7584003FA4175BA8F36941FC75337F174CD250B3DE054' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Test-WildcardPattern.ps1'; Sha256 = 'CF3B89A224DA54E627A1472CB96F67DD97FA337021ADD8190005E29BAEC4ACB8' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ThrowError.ps1'; Sha256 = '79AC9AF75E7BE96C0C266E20198F83E98EEB91B121D0CA28A8C0BDFAF6B84E4F' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-ModuleAuthenticodeSignature.ps1'; Sha256 = '18E95ED3481BAA033EB5CF5FAE2D3CCCFC5BFA6282AADCE2EC0B913B2E947032' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-ModuleCommandAlreadyAvailable.ps1'; Sha256 = 'FB5548F1C91DE9D737527C623AE66428D4481A2095177BF268588DC101371DFB' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-ScriptFileInfoParameters.ps1'; Sha256 = '447341AA46F2BEB96483A2D479889BD07A464310439FB49DD3BE8993042CEF94' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\Validate-VersionParameters.ps1'; Sha256 = '2A545C6F69515F3586D3BD348CB38E1DAD0135E06D145996A5BE18A7F4D9654D' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndAdd-PSScriptInfoEntry.ps1'; Sha256 = '3C4356172544FC315E9F0569332313B2DFAB6AB3B0B110477054745582296EF7' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-AuthenticodeSignature.ps1'; Sha256 = 'ECEB28C447FB867E7CC011C2843134F54738BEE1183C821EA94ACFBEC67C3613' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-NuspecVersionString.ps1'; Sha256 = 'EB5973BA401B725844271AF01A2A6F312A5EC4165DD92CCE2337D36F4CAB15C9' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-RequiredModuleDetails.ps1'; Sha256 = '685CE7F5A0FA63F3DF6D686C60B6B54C0D2BA07755B019D64AEF9C90B1E60274' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-ScriptDependencies.ps1'; Sha256 = '731D1372D75CAFF31242E0B989B0FC0E21167249C872F80D19C76D10D5026B6A' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndGet-VersionPrereleaseStrings.ps1'; Sha256 = '9C34E1025DBF0DCD7F64E39CA10CFC1F135758E73B7967EB3F3B87492A56A7A4' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\functions\ValidateAndSet-PATHVariableIfUserAccepts.ps1'; Sha256 = '2AD1491CE3FA85994D0594F191E7ABF21D7C9B78A6D9BB1FB2CA8843D9F31954' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\modulefile\PartOne.ps1'; Sha256 = 'ABD4AFF82E8E7FC071888444AB5082F558B28F60D268ECC9F4B6B8386E5EC467' }
        @{ Path = 'powershell\Modules\PowerShellGet\private\modulefile\PartTwo.ps1'; Sha256 = '68885C731FF346B78506918E4E9A643064E6377F2890C17AE34609C111A850D4' }
        @{ Path = 'powershell\Modules\PowerShellGet\PSGet.Format.ps1xml'; Sha256 = '54D1573925C896FA43920EAA74E695E42392503B419C8074A89D9B5E7875A9CD' }
        @{ Path = 'powershell\Modules\PowerShellGet\PSGet.Resource.psd1'; Sha256 = '69F5CAC69856E52ADE0A8384CE827E03F66C82BAABA811F85BC2DE5EEEB89967' }
        @{ Path = 'powershell\Modules\PowerShellGet\PSModule.psm1'; Sha256 = 'F61E5D578EC5EAFFD3E9A99B59971B7C10AE4C2872ACAD10FBA3BF793E572E4A' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Add-PackageSource.ps1'; Sha256 = '1C14312E9085D3BED7D38C6C01733E41AA9713D2F9F342EDD439044F9CDC881B' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Download-Package.ps1'; Sha256 = '63C2EA68504F878A82225770A745280402296BA309C121F0B944510C41147B67' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Find-Package.ps1'; Sha256 = 'EA223FF47C2411A672D4310D35662CEEBE41B9E14E02D9DC8EA490E5367F4A07' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-DynamicOptions.ps1'; Sha256 = 'DECBD794810B868ADE1A92A389A55EBF09B002CC8F873158F6EE9267FB9F506B' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-Feature.ps1'; Sha256 = '1FA9086D814FBF819CAEC91D3CCB13B7F95101327BC78681BDDA05D659435823' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-InstalledPackage.ps1'; Sha256 = 'A03597685F44E66A78DECB922EE410C1F18F25C9CF844C7D690A5EFB8D6D5223' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Get-PackageProviderName.ps1'; Sha256 = 'E8FAACF5481DBABC09F9BFA7CC2B3A169E06164782E7AAFF65B17D7FACCB91CB' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Initialize-Provider.ps1'; Sha256 = 'D6714C64E504F236E9EAEB2D38D6BE1B16832106D270E7CE9958A8FC49308A32' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Install-Package.ps1'; Sha256 = '34FD5F9CC7EA6AE5E54308E587093CE421109A3F64D633F05589D1792FAB6548' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Remove-PackageSource.ps1'; Sha256 = '0B33E95AE73E1B733A58873FA2CDE73D94E8160FDD5B8E90125F9689768CFBD2' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Resolve-PackageSource.ps1'; Sha256 = '5E432698D86C9DB51BD2459D014F0FFA416025ED3DC2D90531BE79C47F92F1C8' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\providerfunctions\Uninstall-Package.ps1'; Sha256 = '1CDA0DE0C7862D8E653C152AB66C39949E6D6F2F81526E4F721BB452CD5253C5' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-Command.ps1'; Sha256 = '1ED77E242D9D0E632E956319B2915E422782EFCCC57F6D148C356084D7AA7584' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-DSCResource.ps1'; Sha256 = 'DBCF892F8D0116DAFD77442F7C6B3EC148CA6E8A4F0EC800718801C1F522E867' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-Module.ps1'; Sha256 = 'AF238E24F82F67496AD101D59F60CB3751E2E33932CEFEF5C25ACA173EF32837' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-RoleCapability.ps1'; Sha256 = 'DB86AD8A96ED5EE93229719A47CA824778CE8C63D93351166950775973C9E0DC' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Find-Script.ps1'; Sha256 = '0767A4E2DEFAA9F69B791CEFB5AE16BF89FFCC5B23466581CE54962D68C60C57' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-CredsFromCredentialProvider.ps1'; Sha256 = '7DD024010D55995C4698FAB6A32E1F9F716F53DC8B830484E6DF08A1E6ADD137' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-InstalledModule.ps1'; Sha256 = '5FA520DCF04D1B77C2179B3DB9097D78C6E7ACF914F61688453A105E1CE20D3E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-InstalledScript.ps1'; Sha256 = '0AECF58F817A563F9BAC7C8D2FE243009732A7E3CD12753A3A20BBE82DBEDFB6' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Get-PSRepository.ps1'; Sha256 = 'DE2DBDA4806DA9839F29F2A50E0AEBC32BD92043353004E9460E4DE0840171C4' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Install-Module.ps1'; Sha256 = '3EE072C3C3BD27ABF4C14999959222E382D3CDA914C2B49A42723AD80984C707' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Install-Script.ps1'; Sha256 = 'ECB683E08C19AF5FC6E9EF3D3F6E2808BD1DEFE220977ECF43C88B0A99FD2898' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\New-ScriptFileInfo.ps1'; Sha256 = 'F08B51D97BB86B71486986D76D3C8E5E1A3417B8C4C71A6B3FFE77BBF7E30201' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Publish-Module.ps1'; Sha256 = '5C81A58D6B818D46D197EE21CFE0D3390F0C7806E35133D2942AEC0BD3F20064' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Publish-Script.ps1'; Sha256 = '3086516185819720EBC545535A3C86D3822CEBC4B18614F0D45C839D3D8C7AC2' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Register-PSRepository.ps1'; Sha256 = '49B4C53C42B08EC7964293295275912CAADB13D0D86E6FBDB1FD5ABE06510013' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Save-Module.ps1'; Sha256 = '18652D85CF801363B53DB52394C6508549DA839A2608A66BA523B009ADDF60AA' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Save-Script.ps1'; Sha256 = '49CD15E5A15EF6ED67EE8CC269E7C659C7B49A0135124225664F23032AC915D6' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Set-PSRepository.ps1'; Sha256 = 'AB92CCCDBC4A22D0267429A3B807122C4CA2548F6966E9625591D815D2C17089' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Test-ScriptFileInfo.ps1'; Sha256 = '72E7CFAA7000A5CEA74658F951F1EF2410CB6006DF67D1DEED1DD98099B2E2B4' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Uninstall-Module.ps1'; Sha256 = 'D71D24A08AC132914FA9B7D3458CEF3FB0B026E39D86D9BFA5F83A77B1FB4873' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Uninstall-Script.ps1'; Sha256 = '12D17CE9314528969D6D7AAF474210D54608BDB171CE4F3D9060C9487321D862' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Unregister-PSRepository.ps1'; Sha256 = 'DDF487D90E52B6F8A47EF4E2EBE191BBF3B065FDDEFE8F39B16B30A85DB41C98' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-Module.ps1'; Sha256 = '8E614E1742F46B97E72D175A781E18C2B5CEA4406D042A3DE3FEDCBE32C5336A' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-ModuleManifest.ps1'; Sha256 = 'DE04C5C243CDADDAC2E9565D46FA6F67E435016917AD06393F22909B8F481CFD' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-Script.ps1'; Sha256 = 'CA8395E734E3790BFE70D4923A13BE5F084FAE9ED41AC14BF6ED8C96DC03088E' }
        @{ Path = 'powershell\Modules\PowerShellGet\public\psgetfunctions\Update-ScriptFileInfo.ps1'; Sha256 = 'FC329952C3C7A3D78C9940B3D514623970EB2F58E19A06DF29E5F6CCEF7AF32D' }
        @{ Path = 'powershell\Modules\PSDiagnostics\PSDiagnostics.psd1'; Sha256 = '3EFDBBBECA7332E4B0EDDC75ECE1266E4ACBC7027A30700296707C01C1939130' }
        @{ Path = 'powershell\Modules\PSDiagnostics\PSDiagnostics.psm1'; Sha256 = '802B7E637C3FF189E1B096244A0A9939D9389BCFCEA1C5CABD7AE8FEC3204EF6' }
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
        @{ Path = 'powershell\mscordaccore_amd64_amd64_11.0.26.53018.dll'; Sha256 = 'B740E593A88597C568A52A3045764C572C56EF6B971ABAA463E58C633B8D0505' }
        @{ Path = 'powershell\mscordaccore.dll'; Sha256 = 'B740E593A88597C568A52A3045764C572C56EF6B971ABAA463E58C633B8D0505' }
        @{ Path = 'powershell\mscordbi.dll'; Sha256 = '25DE971694981E0377E1DB29E6EA953F997A31DEA79AF1FD55E6EF7A563072C5' }
        @{ Path = 'powershell\mscorlib.dll'; Sha256 = '064BFE93FE329645645690B9489F8281D566C53DFFC70D88182A011898DC6301' }
        @{ Path = 'powershell\msquic.dll'; Sha256 = 'D363DE7B6B08B3C68F0BC87AE74843CB152067A9EA589A265631895F41A0CA45' }
        @{ Path = 'powershell\netstandard.dll'; Sha256 = '19F731EF9A7650C7DA0022413749E9CF4189551C5944C4D517BD8B09686B0CAD' }
        @{ Path = 'powershell\Newtonsoft.Json.dll'; Sha256 = '534274C765ABFEB7267E65CE6627DD534BFFEA50C1B1A5DB5BBBF2729AE80D71' }
        @{ Path = 'powershell\PenImc_cor3.dll'; Sha256 = '7C675E3E0F1C6F40FA77F1370F9E9F75CD68AE4CA9F964A4D322686C467E10DE' }
        @{ Path = 'powershell\powershell.config.json'; Sha256 = '98C0E5B6EE17EB8B8F4E4940C2B2528689CEC8470DB4BDE427AD16D90D6A52D4' }
        @{ Path = 'powershell\PowerShell.Core.Instrumentation.dll'; Sha256 = '3D341B3E9C71A4A843EDA0FE0D0D1B5B604F4BEABD64AC4E57C5B5D313C4428C' }
        @{ Path = 'powershell\PowerShell.Core.Instrumentation.man'; Sha256 = '8B2585E50EDE697905DFDB8E3878DA2AB42039135BA23E377207CC8D96E8125F' }
        @{ Path = 'powershell\PowerShellCoreExecutionPolicy.adml'; Sha256 = '2B8C4B7D5BD585431FBF918F223A9B932D80EB9703A1976A1CE3492D4DD26966' }
        @{ Path = 'powershell\PowerShellCoreExecutionPolicy.admx'; Sha256 = 'EE8EB99C1E66009D95AF46E4F6C8F5C13563C9A0AD827E631149176A1B8D34D2' }
        @{ Path = 'powershell\PresentationCore.dll'; Sha256 = '1A85140A4AFA6D8460D801431D0A31EFF365819EA2CCF233B1E51AFDD70B5EBB' }
        @{ Path = 'powershell\PresentationFramework-SystemCore.dll'; Sha256 = '1A233D203843E60AC61F95997FEAC60EBBB71F364E54AFB6CE7F472B94D517C4' }
        @{ Path = 'powershell\PresentationFramework-SystemData.dll'; Sha256 = 'AC0825BC386634F52553C1AB4999863382EB1C5304ED3185F4AAE77C1660ABD2' }
        @{ Path = 'powershell\PresentationFramework-SystemDrawing.dll'; Sha256 = '3B01AB5BD0A2BD435FA43A2616C0B234EDB8D388D28A81EEB9A05B25E1783789' }
        @{ Path = 'powershell\PresentationFramework-SystemXml.dll'; Sha256 = '8A3E73982B3043CE18192DD36649C6BF08BB8E6BB22BA7AA83F1EA6C21A228A7' }
        @{ Path = 'powershell\PresentationFramework-SystemXmlLinq.dll'; Sha256 = '101A71D4362EBD17C83BB5C2CAC995804EE5C85AC3807931DBD1338BBBF5D18F' }
        @{ Path = 'powershell\PresentationFramework.Aero.dll'; Sha256 = '35F1149B888FFF62F5FC5DE8D8CF6A16075A29BB7FD81731CD8C923727D38A93' }
        @{ Path = 'powershell\PresentationFramework.Aero2.dll'; Sha256 = '6FF405C0D2BF104807CEB3B71D44ED958B8DC0466A8983325DFAE1413D8E4398' }
        @{ Path = 'powershell\PresentationFramework.AeroLite.dll'; Sha256 = '0973CB1F068E96EB9C7C8D40E33580FC0F6400FE4EDEDF99F8CEF13005E0EEE1' }
        @{ Path = 'powershell\PresentationFramework.Classic.dll'; Sha256 = 'BFE480B65C3956B76CC86418C231F475C4C69DC22FAF1C73E13F1845BB60F6C7' }
        @{ Path = 'powershell\PresentationFramework.dll'; Sha256 = 'D656DE6C48AD2217095A3BD0FC44CF8AC5D3D48E770D2B009C08BEA1B7149461' }
        @{ Path = 'powershell\PresentationFramework.Fluent.dll'; Sha256 = 'B8E3F63685813FA00925245DC9B88C9871AD337CA63556B38E35D4EE0CCBD082' }
        @{ Path = 'powershell\PresentationFramework.Luna.dll'; Sha256 = '3B3FBBCFC3887ADCBE2B600845D70DF44905EDFC46BD0C8ADDAE250A1DA5F678' }
        @{ Path = 'powershell\PresentationFramework.Royale.dll'; Sha256 = 'FEC053DB759B38B74EAC21CF794221FF2C7E8D7EBF2B1FF469150AC50A912C2A' }
        @{ Path = 'powershell\PresentationNative_cor3.dll'; Sha256 = '60DF3D225EB314900ED5F8B2F34672B695F5DC78BC6A7E84AAEA4F7838233B8E' }
        @{ Path = 'powershell\PresentationUI.dll'; Sha256 = '7375D0EE191AF0C7176A455658B007CB3258B33A2F4AB68345B4C14603D1D373' }
        @{ Path = 'powershell\preview\pwsh-preview.cmd'; Sha256 = '7A24CB96B62009CFFB38C85B6ACBF48A5DB5746459B85FF3E727BD952FFD8832' }
        @{ Path = 'powershell\pwrshplugin.dll'; Sha256 = 'AB16ACC15BFE2EDC54793CF363DAA7C786317B592DCF8DEE33E1D433D8A254A5' }
        @{ Path = 'powershell\pwsh.deps.json'; Sha256 = '9BF240A55283C08AB74ED038E50F55736D6C82BBEA81E9A4159B78E62BBEFD05' }
        @{ Path = 'powershell\pwsh.dll'; Sha256 = 'CA666B3018769A0B4D1FA7164C9E3BA7E383E5EFDA15227EC99B21C2A0613EC2' }
        @{ Path = 'powershell\pwsh.exe'; Sha256 = 'F2833E07A5A7D59153FFC63DB83BD6B62F6C63FFD8B5B5099A2FEADF6B605336' }
        @{ Path = 'powershell\pwsh.profile.dsc.resource.json'; Sha256 = '378030311FCDD7A8D6C401142275BAEB6C031307EC2E12F51399B84851906380' }
        @{ Path = 'powershell\pwsh.profile.resource.ps1'; Sha256 = 'D70DEAD4E97891A100D3EC5CEFEC2D5F4E8FE1645F4619A5E4AFE6C629A8DC7D' }
        @{ Path = 'powershell\pwsh.runtimeconfig.json'; Sha256 = 'A3AA238C313F73F56AF1B2E280AB1082B4B0B92A4037DC76665C2D2205408A0D' }
        @{ Path = 'powershell\ReachFramework.dll'; Sha256 = 'B442D7DA8453564745AE27F2AD893CC46C01B07CBBB2C087A903748E6F3CC741' }
        @{ Path = 'powershell\ref\Microsoft.CSharp.dll'; Sha256 = 'EA86D4B5E4F9386048757C9AE1200C099B870A43A38A00F1643E231D6F4FD5AE' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Caching.Abstractions.dll'; Sha256 = '35533FCFDD3B0D2FE0986954B8B6BA2F8B5EE00B51F731493CC09D9E4360ED2F' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Configuration.Abstractions.dll'; Sha256 = '27C373A91C0475DA62A0CBB27E15F6C945CF015E22F784F1FE1C184FB18A8FFC' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.DependencyInjection.Abstractions.dll'; Sha256 = 'DE89A97778CD386A967B80D8DEF1AADB7B9D1CC150B4D2CD5BA5DAE2713D8B98' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Diagnostics.Abstractions.dll'; Sha256 = 'D2FF4B52AC56CEC179CBD6736AE1772F9E40759FD9271E60FA82D1B4FF31164A' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.FileProviders.Abstractions.dll'; Sha256 = '77648D85E382DCBD7999D891A5129326E9D83F14ADB068255F5DD470A9CC3A30' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Hosting.Abstractions.dll'; Sha256 = 'D6949A81A161806D58478628488758F9BA34E318A313064CDAEDC83731C9125B' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Logging.Abstractions.dll'; Sha256 = 'F4DE0B1C1E54A1BA656A761A468FD6F2E7ABE11E83BE14ED8C7D4E5EE08966CF' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Options.dll'; Sha256 = 'B5970B45B33E50A16FA22AE29FE20A644405E54570222FBC832F6E5109194041' }
        @{ Path = 'powershell\ref\Microsoft.Extensions.Primitives.dll'; Sha256 = '86A43425DDAB68A6237C9B95348246C35F499D101C3F63C0C40BEBA02528DD0A' }
        @{ Path = 'powershell\ref\Microsoft.VisualBasic.Core.dll'; Sha256 = '31A6530EDB6D605A12CA9F646F2CCC50ED9234093569A89B3EF3668F5FC97DBC' }
        @{ Path = 'powershell\ref\Microsoft.VisualBasic.dll'; Sha256 = 'AA43724287688E2FE66D7A5B9DEF70B88F683E90B6AB2AA9BBED90BDD990298A' }
        @{ Path = 'powershell\ref\Microsoft.Win32.Primitives.dll'; Sha256 = 'A4E29A6B05B6237F7707247CFCA219D0E3C904DABB591F8D4F82BC70ECE44479' }
        @{ Path = 'powershell\ref\Microsoft.Win32.Registry.dll'; Sha256 = '640ED913B41C8E51A3F575BF51F837B54913F6F81D88C96D8C7C947B9F8DF61B' }
        @{ Path = 'powershell\ref\mscorlib.dll'; Sha256 = '5F5BE3F9F5EE6F6181FD3670175028EF09A5A20AC649D676B9FAD90964178B09' }
        @{ Path = 'powershell\ref\netstandard.dll'; Sha256 = '19F731EF9A7650C7DA0022413749E9CF4189551C5944C4D517BD8B09686B0CAD' }
        @{ Path = 'powershell\ref\System.AppContext.dll'; Sha256 = 'F65939AD2679B43D123503538A77C4FB19B45B6ADDB664B6CA1840A08CE53914' }
        @{ Path = 'powershell\ref\System.Buffers.dll'; Sha256 = '6C9AC4C10BAEA1BE4D2BC4E81483A15086FC705FEDEEBEEB58DC76007350BBBE' }
        @{ Path = 'powershell\ref\System.Collections.Concurrent.dll'; Sha256 = 'E6ADC90CA255093CE66EC85AE19BC872A115B402B1A408A247D3BF7041AE237A' }
        @{ Path = 'powershell\ref\System.Collections.dll'; Sha256 = '49D4FD2BB66461E129E573AB4758537D3C72973AB48C6091E3F431C5281DFED2' }
        @{ Path = 'powershell\ref\System.Collections.Immutable.dll'; Sha256 = '680E6B85F06A7F18FDC911629B7BC476BBAE5F7AEA77D69B289BB9AD694FB250' }
        @{ Path = 'powershell\ref\System.Collections.NonGeneric.dll'; Sha256 = '0DC07CA4BBB6595B761AFEA342375CFFB58C410C0FF03D83D709957F87FEE50F' }
        @{ Path = 'powershell\ref\System.Collections.Specialized.dll'; Sha256 = 'D403563CCBFDD55809AC5B58AEF0282254FD7750A1A1765FE1A9A65BDBA0E4DC' }
        @{ Path = 'powershell\ref\System.ComponentModel.Annotations.dll'; Sha256 = 'CC3144D268A2099F7D40D4B680BE1342FDF2F68B028C3E51C441C5A18A011957' }
        @{ Path = 'powershell\ref\System.ComponentModel.DataAnnotations.dll'; Sha256 = 'EA91F0D53EEBD584D37B90585AC2CF2B505ADD43FA6DB35CA080F60292019A03' }
        @{ Path = 'powershell\ref\System.ComponentModel.dll'; Sha256 = 'A7BDDD9978EEDB2329C6109884BFB3E9AEC9DCD2510F1DF0069CCA9A270FC166' }
        @{ Path = 'powershell\ref\System.ComponentModel.EventBasedAsync.dll'; Sha256 = '249F2E5E1DEC4DC63ADC05702B9863CE655E733E057A22C544C9248ABDCCB354' }
        @{ Path = 'powershell\ref\System.ComponentModel.Primitives.dll'; Sha256 = 'CA20FDF2ACB7328FDAEB0C193B38B6E0A1BE284D6A193D9B751F45A748561B0F' }
        @{ Path = 'powershell\ref\System.ComponentModel.TypeConverter.dll'; Sha256 = '800401C5F8C76C50A3DEAE5D562CF3BFB06D6992563B64EE86355C1AF4BF644B' }
        @{ Path = 'powershell\ref\System.Configuration.dll'; Sha256 = 'BF43DC34AF31D825F65F1E1B8CA1D23562D633C4D588960213D63B4A0AFC8DDE' }
        @{ Path = 'powershell\ref\System.Console.dll'; Sha256 = '4A1B988CA5FD62BAA384F0D9893CA64CFA66F5DB63432375AB77ED2035439977' }
        @{ Path = 'powershell\ref\System.Core.dll'; Sha256 = 'FDEC7FDA6D062C9AD5F36C2F553C6D7397CBC3CC3AC64429F79677CCF780AC3D' }
        @{ Path = 'powershell\ref\System.Data.Common.dll'; Sha256 = '9D07756EE563EF02FE71C3F7458313518FA0DCE011B3E98672B8A7D1AFFFC19A' }
        @{ Path = 'powershell\ref\System.Data.DataSetExtensions.dll'; Sha256 = '135C49FCAAF7A08F25754B312C5C43869D6AF1955E1C4386CB635E7ACDF82BA5' }
        @{ Path = 'powershell\ref\System.Data.dll'; Sha256 = '4ADB1FEBE271BE2AEFFD0CE1911CF4FD55C0EFCED64899A2014C304E1E910D9B' }
        @{ Path = 'powershell\ref\System.Diagnostics.Contracts.dll'; Sha256 = '936111B68B7092DE914CC91AD578084F86864129765048412E630D0A5D9CF672' }
        @{ Path = 'powershell\ref\System.Diagnostics.Debug.dll'; Sha256 = '1860A7C4B5C876AED0E21D8A8635FFBC174B8E171BCAF400B466B8C44D0AEFF1' }
        @{ Path = 'powershell\ref\System.Diagnostics.DiagnosticSource.dll'; Sha256 = 'D1D7A26D1B27EB3DCBAB3DDC9BD39479C11496D75E451F4214B54783ED205D98' }
        @{ Path = 'powershell\ref\System.Diagnostics.FileVersionInfo.dll'; Sha256 = 'FAA4683E8A4B120B6C64E803A4F6D0AC75107B361994A538395D4F41B9230842' }
        @{ Path = 'powershell\ref\System.Diagnostics.Process.dll'; Sha256 = '01136CFF468173FC614D13FC3676B8A739E8BF091BA722457DEA7D1201B4A463' }
        @{ Path = 'powershell\ref\System.Diagnostics.StackTrace.dll'; Sha256 = '09CD4A27E718E0874D7552A8D9F569C7D2C9F114FF235C1060E8B485AA746E37' }
        @{ Path = 'powershell\ref\System.Diagnostics.TextWriterTraceListener.dll'; Sha256 = 'C9230F012E6AB68F582DF4AE885A8E07293FB65F218BD19C3D7CBEA77676A021' }
        @{ Path = 'powershell\ref\System.Diagnostics.Tools.dll'; Sha256 = 'E61D6CCBE36948D74EE980267079C95A8BD0C652FD72F9463E2112A2DB3671A5' }
        @{ Path = 'powershell\ref\System.Diagnostics.TraceSource.dll'; Sha256 = 'C0C4DB539B3A81413411FE64E589A075498F209E7F434F95490686160A0EC6B8' }
        @{ Path = 'powershell\ref\System.Diagnostics.Tracing.dll'; Sha256 = '7E9CF388524BACAEAF97EB1E27ABDF64CAA520593C529541E908327D5B0713DA' }
        @{ Path = 'powershell\ref\System.dll'; Sha256 = '984CC9FDF353DF1223FA85276EF0F5CEB9EE63A64160A5755C1B85DA6A00577B' }
        @{ Path = 'powershell\ref\System.Drawing.dll'; Sha256 = '9BEC298C177B229455D24A61342FBAFEDC2C4880E16992AC62974F91EFFE976F' }
        @{ Path = 'powershell\ref\System.Drawing.Primitives.dll'; Sha256 = '0C481AC7ACFBC0B6F89274DB32B821F58813528B1D9A66E1F3154179782BECCD' }
        @{ Path = 'powershell\ref\System.Dynamic.Runtime.dll'; Sha256 = '56A47A8980E6B4D1096430A859FE0784D8802AF21EDDBAAF315E2A872981F64A' }
        @{ Path = 'powershell\ref\System.Formats.Asn1.dll'; Sha256 = '3ED6083B3CF381E34EF249C3418B7C39F88DB1A3078C43AE095F5D9E83010F0E' }
        @{ Path = 'powershell\ref\System.Formats.Tar.dll'; Sha256 = '2D8A4143583C4E1EF278CBE0B5C47651BA0265387D29F99727A5B4F323ECFEFD' }
        @{ Path = 'powershell\ref\System.Globalization.Calendars.dll'; Sha256 = '8CB1409D038696E623E792942B1A8BDD709EF65B14F680BBEE1E262A52D485B7' }
        @{ Path = 'powershell\ref\System.Globalization.dll'; Sha256 = 'F8C930E23D6D7A07426C06B1E88E464913D30B4BA5B272D300AF5F034890D46B' }
        @{ Path = 'powershell\ref\System.Globalization.Extensions.dll'; Sha256 = '88F7BDFE8751BA0C95FE90A1FD8F52E05DB9843D7622DD0C6403F583B9343BB9' }
        @{ Path = 'powershell\ref\System.IO.Compression.Brotli.dll'; Sha256 = 'A903B89A8A193B341DFCE882D5CFB287865B711F6AC1A584FF35D2CBF780A47A' }
        @{ Path = 'powershell\ref\System.IO.Compression.dll'; Sha256 = 'BE7B6EEE44DA52C2D3E13C18895B4614B58501E8E52DA1A63F6C2441A944CC5E' }
        @{ Path = 'powershell\ref\System.IO.Compression.FileSystem.dll'; Sha256 = 'BD9A1ACA6130673A8AD3F206BBE0A8298A885C68FF4FE3C20CB782C293330309' }
        @{ Path = 'powershell\ref\System.IO.Compression.ZipFile.dll'; Sha256 = '9F489C5028C77B3B0C565181ACD8EFFFDB8C1D0032CD5E334209CA339E531EF0' }
        @{ Path = 'powershell\ref\System.IO.dll'; Sha256 = 'FFA15DD261756997686E17FC091FE0934256D6021C96E8E46550AC71B2C247B2' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.AccessControl.dll'; Sha256 = '67673969B917BD36D386E079DA3D1C63B84CFC4B67A7179AD9FD105CF7C1FD64' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.dll'; Sha256 = 'B63B27D079825FE6F58FDA763C915E65086E48650EC99BE7E770406224831EA7' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.DriveInfo.dll'; Sha256 = 'BEB101B7857CA2EFE661E0740F0E007123A20B3C5E58C1F25B477702A682A713' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.Primitives.dll'; Sha256 = 'E186EEFBF16884CFB040E001BD58468ECE1C76F6C9D8246F690E3B59648F9C8B' }
        @{ Path = 'powershell\ref\System.IO.FileSystem.Watcher.dll'; Sha256 = '3018A23172FE0519ACAB609224E16A858EAE32A9997284A56FB85E6AD8C86A73' }
        @{ Path = 'powershell\ref\System.IO.IsolatedStorage.dll'; Sha256 = 'F758C13F0FDF0FEE48E1BE65153EE20A6A3E434046F7CDA34C6D5A83B791232E' }
        @{ Path = 'powershell\ref\System.IO.MemoryMappedFiles.dll'; Sha256 = '86FBB85467F7279739CED4FD735827461653EF0CE62630C0715F06BDBF45EE04' }
        @{ Path = 'powershell\ref\System.IO.Pipelines.dll'; Sha256 = 'DE25577B9C8B52430AD81C03EA0127BBE0EDCCE6E779DEA4A2DD13FDB5B48BA3' }
        @{ Path = 'powershell\ref\System.IO.Pipes.AccessControl.dll'; Sha256 = '72E6850250811A4CC5291FB92495060B0041D60616DD83AA8322F208E58F9199' }
        @{ Path = 'powershell\ref\System.IO.Pipes.dll'; Sha256 = '767B38C4CB11098A36D84664BEFCA5664E902643C1D457983A57E5C7140AC27F' }
        @{ Path = 'powershell\ref\System.IO.UnmanagedMemoryStream.dll'; Sha256 = 'DF78D51B2EBCFA39C4265AC590372815EAD6535384C828D0EE88C745EDEB3C5A' }
        @{ Path = 'powershell\ref\System.Linq.AsyncEnumerable.dll'; Sha256 = '64079B9CA92AE5F2793CCD970D0A03B559F68F90BE1F5BA7ED3E45B7C9F11B79' }
        @{ Path = 'powershell\ref\System.Linq.dll'; Sha256 = '642827E0D42494D731E2B02A7F10A6047425324834A0F723755DE7D6BBC55E9F' }
        @{ Path = 'powershell\ref\System.Linq.Expressions.dll'; Sha256 = '3791D9FE81B981F5CCE2EE0433EDEBB03EC90629BA8D3A72C748FC9FE3457475' }
        @{ Path = 'powershell\ref\System.Linq.Parallel.dll'; Sha256 = 'EBAAA71627561D75919E40B5F7C2A9D16E06102FEF7282C5AFB98B62B3AD8BFF' }
        @{ Path = 'powershell\ref\System.Linq.Queryable.dll'; Sha256 = 'CC807CCCE69281154F5E49E3F8ABBF62E8437DB3FCD3CD132ADC6A8651A0B08D' }
        @{ Path = 'powershell\ref\System.Memory.dll'; Sha256 = 'B7F90DF6EDD22166C4D3F506646B4DFA087113C6045440C4D6C4241996841285' }
        @{ Path = 'powershell\ref\System.Net.dll'; Sha256 = 'A488495275905172415BD37BE294F5988AC849288FE0483024070F24FDCCA656' }
        @{ Path = 'powershell\ref\System.Net.Http.dll'; Sha256 = '3CBF7CDD03D13F8B313A61E2CE99C91DF05E0789EBA745B522A431D87B611E4B' }
        @{ Path = 'powershell\ref\System.Net.Http.Json.dll'; Sha256 = '604A6CFD8FF7B605EE6D8EF4C06CC434ACFCA12BE599EB9B48013B369FE30C1A' }
        @{ Path = 'powershell\ref\System.Net.HttpListener.dll'; Sha256 = 'B36A6796E1F8857F7F1E2DE316685CB592D1C540C30014693507FB976176D6ED' }
        @{ Path = 'powershell\ref\System.Net.Mail.dll'; Sha256 = '952C8FE57D40B25E4A4EB95113F0084355E34A9167F583276E6DA35839ED88C2' }
        @{ Path = 'powershell\ref\System.Net.NameResolution.dll'; Sha256 = '850DE5CE236940494964F76A5220120E0AA71142A290F7F3BDC003E34499F8B2' }
        @{ Path = 'powershell\ref\System.Net.NetworkInformation.dll'; Sha256 = 'E2088FAF805929CB757C6100AB121787E60D5B8583C10915C8ED6556E213DCAC' }
        @{ Path = 'powershell\ref\System.Net.Ping.dll'; Sha256 = '6284EA38DD21435CF51223FA9A43969B9D89626D2DBDAB3A0433B7B4A9937317' }
        @{ Path = 'powershell\ref\System.Net.Primitives.dll'; Sha256 = 'C1809C2342B35BE1D18485552B1DA6B9B04B98981CA8FB2C8DF4D8F7CB150D0A' }
        @{ Path = 'powershell\ref\System.Net.Quic.dll'; Sha256 = '086228804691F932832554E45DAB712EB65700602D36E47DB6924350D94C3039' }
        @{ Path = 'powershell\ref\System.Net.Requests.dll'; Sha256 = 'B34C2A61CB1A8EA3E159005922583C7EC43CC8DAAFD7168A01413734CCC9D6E6' }
        @{ Path = 'powershell\ref\System.Net.Security.dll'; Sha256 = 'C78824EE5FC5B252D1EF40D45AC72ACF24FB37A56CF894C7301F8066292B8A91' }
        @{ Path = 'powershell\ref\System.Net.ServerSentEvents.dll'; Sha256 = '333A521EA0EB2264126C0A6F09437E050CEBE1CECC46BFF1A9FCD0884872E4D8' }
        @{ Path = 'powershell\ref\System.Net.ServicePoint.dll'; Sha256 = '64F1FB7910EB1ADAA5729B520655C7C31CAF6EA640485AE948E93CDC87C0F088' }
        @{ Path = 'powershell\ref\System.Net.Sockets.dll'; Sha256 = '970BE9F72D53CD64FC090134E730668ED469F23F29A27FBEDC4F02835BB06973' }
        @{ Path = 'powershell\ref\System.Net.WebClient.dll'; Sha256 = '75DE71ED9DC9616067219F78C6019B95CAF5499BFD0761BAE06D3CB8D011DA51' }
        @{ Path = 'powershell\ref\System.Net.WebHeaderCollection.dll'; Sha256 = '9E4C99E34A12186CEF2287932727884955929B722DE8B804D3329D5298067698' }
        @{ Path = 'powershell\ref\System.Net.WebProxy.dll'; Sha256 = '5527A41F97AB1D9AD6658BBB2F2A16CABADBEA711A9B7ED31834670F8387171D' }
        @{ Path = 'powershell\ref\System.Net.WebSockets.Client.dll'; Sha256 = 'F9C9661DB2CF2F1F3AA7C98CFA303E7091E4813437B36E2F51BEFEEEE9874023' }
        @{ Path = 'powershell\ref\System.Net.WebSockets.dll'; Sha256 = '51EC750E052649CCAB5E33B55428608FE32578715224554620B78976D1530EB8' }
        @{ Path = 'powershell\ref\System.Numerics.dll'; Sha256 = '2CE173352E1D6D6914651B47805EB2277730E983BD993B4C0622A2B653B93870' }
        @{ Path = 'powershell\ref\System.Numerics.Vectors.dll'; Sha256 = 'D8EE56CE535F22433A353C4123039E599F3C25FE9FE4FE71888E707C695D3ED1' }
        @{ Path = 'powershell\ref\System.ObjectModel.dll'; Sha256 = 'C077C1A8D7EBA11493AF8F9D561AB6CCB47D6398C8777B897A0624B4F194EC8E' }
        @{ Path = 'powershell\ref\System.Reflection.DispatchProxy.dll'; Sha256 = '4F6B4C89735A73AAD8822F872F0143C4AFD3D07D9A4D0F02746F3D937155B5C4' }
        @{ Path = 'powershell\ref\System.Reflection.dll'; Sha256 = '0BE7176091316419631F5CAD813D822A4F4A001A419933796953C95D6836A47A' }
        @{ Path = 'powershell\ref\System.Reflection.Emit.dll'; Sha256 = '7703122632778666E836FC66815357A84CF015838BED93FBF1CAC5EE599A74D9' }
        @{ Path = 'powershell\ref\System.Reflection.Emit.ILGeneration.dll'; Sha256 = '156539F2AAB2662696B4F2B784B82E526DEF66F38D3DDC804DA633C5D9AE5DFE' }
        @{ Path = 'powershell\ref\System.Reflection.Emit.Lightweight.dll'; Sha256 = '470F23600D2EC374CCB6F0EB5DBC7F6EA5CFCFD9D486E37C15A1413800C85A9A' }
        @{ Path = 'powershell\ref\System.Reflection.Extensions.dll'; Sha256 = '48F2C9DE2627ECD959DE7865997798023023387E75B1BD3582F2BC3C500EE36B' }
        @{ Path = 'powershell\ref\System.Reflection.Metadata.dll'; Sha256 = '0D8A4879E90BAFA4857A316535A853E471BFF154DEDC31051BFCA7DBECF1DC82' }
        @{ Path = 'powershell\ref\System.Reflection.Primitives.dll'; Sha256 = 'BA63D4600B45EE2910CC743EE974A1DE69640ED608E23B8B9529B0BACB2F47D9' }
        @{ Path = 'powershell\ref\System.Reflection.TypeExtensions.dll'; Sha256 = 'EAF01DEBA7B0695DFC98AB44483EF2D658A38066DC19E260F3B7AF60407FAC7D' }
        @{ Path = 'powershell\ref\System.Resources.Reader.dll'; Sha256 = '51B8B0BA05D342881134FD171EDC84227066951A6A2D869E318A4FF2E97B82C8' }
        @{ Path = 'powershell\ref\System.Resources.ResourceManager.dll'; Sha256 = '38FF823D624A1FC805C0953D193558544A4FE3B81D551C47E64ACB10F9959F0A' }
        @{ Path = 'powershell\ref\System.Resources.Writer.dll'; Sha256 = 'B5A3E1C7DA76F3FC73BAF2A2837179FCCFD3ABEFEF545B15B06656AB9EE2F9DC' }
        @{ Path = 'powershell\ref\System.Runtime.CompilerServices.Unsafe.dll'; Sha256 = '5E4FAD5B6A6A8076AD7A3F8BBF9206DBD6251820B3025D25FDA17913E7E4C27C' }
        @{ Path = 'powershell\ref\System.Runtime.CompilerServices.VisualC.dll'; Sha256 = 'C07D5B87F2E8FE4E6F907E152C35DDD775C90BA5092A6B572E14774066B172B3' }
        @{ Path = 'powershell\ref\System.Runtime.dll'; Sha256 = 'BF6F2F2426DC1D43078C1AA0310264459C9D3D115F55EB7EC15027381816F46E' }
        @{ Path = 'powershell\ref\System.Runtime.Extensions.dll'; Sha256 = '0AB15FCD8B45ED4182590EC5EF20855126F2AAF555EA2B83388BE12AD5B8005F' }
        @{ Path = 'powershell\ref\System.Runtime.Handles.dll'; Sha256 = '80573A03543793559045A566636F7ED5B71E39807E4A6DD9D384BD7F8E9AF7C7' }
        @{ Path = 'powershell\ref\System.Runtime.InteropServices.dll'; Sha256 = '7D5744B9B082BD7B75DE2A5C86C8C9F5822B10995985B152C2A70E7C0243664A' }
        @{ Path = 'powershell\ref\System.Runtime.InteropServices.JavaScript.dll'; Sha256 = '4A07EB9DBE6589E7A15DDBBB069D6B76A8154DAD2E580AC839615C4B3D298755' }
        @{ Path = 'powershell\ref\System.Runtime.InteropServices.RuntimeInformation.dll'; Sha256 = '06802C69F00BF1036E4DDB4B21DA6AE2462215983D27958B923743058165FB72' }
        @{ Path = 'powershell\ref\System.Runtime.Intrinsics.dll'; Sha256 = 'CD9EE61A19E76B818CE6C09FF94D582771026E44957561A714E1E83FF20F77B3' }
        @{ Path = 'powershell\ref\System.Runtime.Loader.dll'; Sha256 = '1C82DE515DDD465ABCC3EDC38823C0011BD1E3E44CC61B7D999FAFB07F16E8BF' }
        @{ Path = 'powershell\ref\System.Runtime.Numerics.dll'; Sha256 = 'FC1C1CF269FD5A40FE92842B55FA07C85310D23D3970B820811E8AE2592C4AFB' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.dll'; Sha256 = 'CA7A84FBBBE9FDFE4B4985FBBE220812D0D0EC96B2883C9EFED276A3E46B74E1' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Formatters.dll'; Sha256 = '540A008B77B84F6A5C0F39563B435D5E632F3E7F6DDB4F2D07B2C0E3D935F67D' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Json.dll'; Sha256 = '59E726E01FD62386CA91F78E99CE1132B654205AF1B0C77428344820C7E2ED92' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Primitives.dll'; Sha256 = '7EC94DAA1CC0D8EE2EFD71245B31B1E4986145DE74A20A484A1391C3A0F818D4' }
        @{ Path = 'powershell\ref\System.Runtime.Serialization.Xml.dll'; Sha256 = '7826413299755323EA95210836172372F096A9FB6A4246FAEC25ED8FE1407F5D' }
        @{ Path = 'powershell\ref\System.Security.AccessControl.dll'; Sha256 = 'F40A6979F52DB5F0BA05CD0DD4E2183F0FC7D7461D050F45CADB705A6D46B01B' }
        @{ Path = 'powershell\ref\System.Security.Claims.dll'; Sha256 = 'D6AC4D29EE65E25A7F241CDA42D37A2A2D887A75D8AB197CB7D4463B6E967E41' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Algorithms.dll'; Sha256 = '5EC6E6025D07B3864888E58A867F7C1FE194D0E4C78E3999988BA30D4BC2799E' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Cng.dll'; Sha256 = 'D9628B3D052EA6C9EDCE45EE113138BB4D5B5F650BF4385E09FEBDCBFDD2E42E' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Csp.dll'; Sha256 = '69F745009D2D198DC7A3560EEAC0A56C4DC7F3BC2D826C2386206B971339B771' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.dll'; Sha256 = 'C06C8AB50077FD9C2A02F7F5091D16B1D7A7245B9E9904ED224076620330EB7D' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Encoding.dll'; Sha256 = '9A374E7BA73B59209E861D6A35BC3F3C70ADD40D0D5D8F3AB8AE345E4654605E' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.OpenSsl.dll'; Sha256 = '5794B3283E6232E2098A8EA054833B9F75B4AA66D2A4DB347C789847DA5F2E8C' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.Primitives.dll'; Sha256 = 'B16544504B4B7BB5C5A4BBC98B52C8BC98BD28825C9F4E134BE859D1A7FD37F3' }
        @{ Path = 'powershell\ref\System.Security.Cryptography.X509Certificates.dll'; Sha256 = '71550C081F0C5D8A3973694071E0E2B372209EE486837FF5F1C0B350E4D9C2C5' }
        @{ Path = 'powershell\ref\System.Security.dll'; Sha256 = '400FF0BB85FC86B736348DE9A7FB87CC57B8BCDEBFBD2175D031BDB1258C16AA' }
        @{ Path = 'powershell\ref\System.Security.Principal.dll'; Sha256 = '586BFEB3393BAD206405CEE6BE047060F92B882FAFF6F797D69A3C58D385F0E0' }
        @{ Path = 'powershell\ref\System.Security.Principal.Windows.dll'; Sha256 = '6CD4264577C306291F2DCACF32D7DA60590E4B2FD930AD3B5D5F22F8B7E3C2B5' }
        @{ Path = 'powershell\ref\System.Security.SecureString.dll'; Sha256 = '20B733F978E51337BBD24C8D3413930DAA5423B0989D2716A39BE7D6E1273AD8' }
        @{ Path = 'powershell\ref\System.ServiceModel.Web.dll'; Sha256 = '2B9BAB8DAF88B3BE380E526753C144A8A3A727BF5C3F64C9FF42250A99F15797' }
        @{ Path = 'powershell\ref\System.ServiceProcess.dll'; Sha256 = '09A9C7678B54EA931A7CC1CEC00A99DBDBCCD8CD81C07D96AC42358357A8AD4E' }
        @{ Path = 'powershell\ref\System.Text.Encoding.CodePages.dll'; Sha256 = 'CB9B3BF2923AF8EC751A7F1E8E75C9AE06AFB1E0A00FF5D217F70C88176FDD75' }
        @{ Path = 'powershell\ref\System.Text.Encoding.dll'; Sha256 = 'B7F4B7E48F6740A37C493144D283AE8BE1EF8170A025A0E987016CA211491D7C' }
        @{ Path = 'powershell\ref\System.Text.Encoding.Extensions.dll'; Sha256 = '9C5EB40BDF013354E3756F08A12FB286F81243C8A3D9274B5E6757058BCEA165' }
        @{ Path = 'powershell\ref\System.Text.Encodings.Web.dll'; Sha256 = '9EFAC418F4B10005460DDB1888CA319A13577DE145364B8FD7BCC677828BFD17' }
        @{ Path = 'powershell\ref\System.Text.Json.dll'; Sha256 = '0764BBB7C72DA71B5F4176801B0AB6CA0D6DCDC3F8C73E445B7AECED38E02D2B' }
        @{ Path = 'powershell\ref\System.Text.RegularExpressions.dll'; Sha256 = '3536C2A354361BEE3A32F44300CFF2ACB048D6315A648A6C5F5E15E14B0FC054' }
        @{ Path = 'powershell\ref\System.Threading.AccessControl.dll'; Sha256 = '38291660B8DE6A80A42819FC50481D6B57D8128822CC8F6F5052866F65AB38C9' }
        @{ Path = 'powershell\ref\System.Threading.Channels.dll'; Sha256 = '758E716C419E23C41C07D1D03B47E049520A9217F19C01F376CA8EFDF16FF525' }
        @{ Path = 'powershell\ref\System.Threading.dll'; Sha256 = 'A5E9C9C7E620C3F7F1DE1393CDB0D40F33AC930667DAC374689E30AC26C8BC27' }
        @{ Path = 'powershell\ref\System.Threading.Overlapped.dll'; Sha256 = 'BD0264C3EB9E8199EC1AAA816A2466E24C3E1E38527191D322CDC04BE7845B55' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.Dataflow.dll'; Sha256 = '0100F91A273236D6764C49FDEBD36D9DD4804EB63EC178087C79F5057340296C' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.dll'; Sha256 = '8683B1C24D8AF982534E89775427E3D81431B28448F0CB58C96F318F8791933A' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.Extensions.dll'; Sha256 = '4D3F69B10CAA688FEFF576C10EB3C43E8F90EEE85B9A76F4911C962B3916E3F6' }
        @{ Path = 'powershell\ref\System.Threading.Tasks.Parallel.dll'; Sha256 = '4A08458BE9E010287F40BA21E78DF31A74893FE179047E0009780DE748204FAB' }
        @{ Path = 'powershell\ref\System.Threading.Thread.dll'; Sha256 = '06BD16FDF1F21A259A668C87679987194663C5E0FE319A949B7DC615F9B7CB6B' }
        @{ Path = 'powershell\ref\System.Threading.ThreadPool.dll'; Sha256 = '20705EF1A117FEF89E736F4ABB40A73F50AC24490CC8A51FBBCE76825FE59E58' }
        @{ Path = 'powershell\ref\System.Threading.Timer.dll'; Sha256 = '18587CF7F71AA6F2B3B9694B62887B75C470525A036D444CA2CFD8EA6706E4E1' }
        @{ Path = 'powershell\ref\System.Transactions.dll'; Sha256 = '0FD1EFC22A77F3946EB6D98AA29A4CDAF865D0D2F96DDA323239C287E2132C71' }
        @{ Path = 'powershell\ref\System.Transactions.Local.dll'; Sha256 = '51636EA5DC6B81BC62C8F2DDE9B99CAB84EB6649ED7C98B11F70172E7D5898FE' }
        @{ Path = 'powershell\ref\System.ValueTuple.dll'; Sha256 = '3B563108990708E6B49A777757C95849026580E4D96B8604D4F0672F9D1190BB' }
        @{ Path = 'powershell\ref\System.Web.dll'; Sha256 = 'FD29832C69A727F3FFAF77B47909B23D827461F3258C8E12B2AC11B834315C3E' }
        @{ Path = 'powershell\ref\System.Web.HttpUtility.dll'; Sha256 = '600E8726D1249085A41BAE4E3E2CF7B45197D7659443B2DAFA252ED708EA0C09' }
        @{ Path = 'powershell\ref\System.Windows.dll'; Sha256 = '0914FCED5556A243D8B6FCE14615A6B98376D5DBE8592DC53F4423316124570E' }
        @{ Path = 'powershell\ref\System.Xml.dll'; Sha256 = '88B8B41AAFD4EB70C5C5400BEEDDB22EA8AAFE9FD482BDDCB8D440BA92060CB1' }
        @{ Path = 'powershell\ref\System.Xml.Linq.dll'; Sha256 = '8D66E68178A52A7549782CCC4297D1A4B5F9D033F33F0DCE837153D63BE142BB' }
        @{ Path = 'powershell\ref\System.Xml.ReaderWriter.dll'; Sha256 = '3D1CCF584ED4F1C8DA52FC1FB3E5571A47576F238504B6527AD73887C07988FB' }
        @{ Path = 'powershell\ref\System.Xml.Serialization.dll'; Sha256 = '7E603BCD62D56C8ABE4C85A7D255AFE0F6E48FF665B70DA681D75E7365F95CC8' }
        @{ Path = 'powershell\ref\System.Xml.XDocument.dll'; Sha256 = '5A1031AEAC2A96A4B90E7242D998ABAC0934AAAAA03A0385BF615210C080F05F' }
        @{ Path = 'powershell\ref\System.Xml.XmlDocument.dll'; Sha256 = '1F86C1964BF9EC47BEA3B496BBED97B570A81EC3E8F1CE9E67AFE041F61DCD92' }
        @{ Path = 'powershell\ref\System.Xml.XmlSerializer.dll'; Sha256 = 'FE3A8E74C7941ADB26B248C5AE81D59247E8E3180E6F30F8D84DC731D86CA532' }
        @{ Path = 'powershell\ref\System.Xml.XPath.dll'; Sha256 = '128694F1AC1990BB45C5A0ED4B3E6A8514248982A66FE88D117A0EE2D1E8D1D1' }
        @{ Path = 'powershell\ref\System.Xml.XPath.XDocument.dll'; Sha256 = 'AEAA8EB9962171F1D2DEC3A60CAD50F5B11C00FA7564A5F6DCA3E697359CB8A1' }
        @{ Path = 'powershell\ref\WindowsBase.dll'; Sha256 = '324D05E38839BC9C3D35F1AA27101AA95373246C97BE9F05368AC76FB60F643B' }
        @{ Path = 'powershell\RegisterManifest.ps1'; Sha256 = '282FCEA2206D0B2D6D39A8DB8C1E6B9B2ED2C7698CA77880B752DD6FCACA1AAD' }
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
        @{ Path = 'powershell\System.AppContext.dll'; Sha256 = 'F65939AD2679B43D123503538A77C4FB19B45B6ADDB664B6CA1840A08CE53914' }
        @{ Path = 'powershell\System.Buffers.dll'; Sha256 = '6C9AC4C10BAEA1BE4D2BC4E81483A15086FC705FEDEEBEEB58DC76007350BBBE' }
        @{ Path = 'powershell\System.CodeDom.dll'; Sha256 = '3212DD4BE4F93B76633FC507BD0F543DDF070BE0C5E618D7F60C2D71E8F06788' }
        @{ Path = 'powershell\System.Collections.Concurrent.dll'; Sha256 = 'CD4BC85F0B76D2C77F6F4492BD155EDBE15E4FDF7590A72F2BF1DC2B33EA0F49' }
        @{ Path = 'powershell\System.Collections.dll'; Sha256 = '991DD721597150C6CF5AA335A353A2F63C6A434AC749219B067482BB26CE10D4' }
        @{ Path = 'powershell\System.Collections.Immutable.dll'; Sha256 = '546B9918E059291C0D9F64BECE3AC4DDDDFB978A806BE758B3E19020C56DFC71' }
        @{ Path = 'powershell\System.Collections.NonGeneric.dll'; Sha256 = '7889536EC9316F8531AF4B7356A21EB1DAE9DC35D9089EA1D6B311DF39A09A67' }
        @{ Path = 'powershell\System.Collections.Specialized.dll'; Sha256 = '4AD55344750AF50520565784AB6B15515805F9704A1B879D8A40628C869FF2E2' }
        @{ Path = 'powershell\System.ComponentModel.Annotations.dll'; Sha256 = '963A6DA8D402EFC4FF7163160342FEA08A6661659D676B223ED5E7342FDBFF7C' }
        @{ Path = 'powershell\System.ComponentModel.Composition.dll'; Sha256 = 'FB5A338C24B37CA2B8AD4554B28019376E0BA704858BE8F9A2076843BF92B097' }
        @{ Path = 'powershell\System.ComponentModel.Composition.Registration.dll'; Sha256 = '097C5B2DC598722EFE2F8E7D4E1D57BC34C01E6F2939C9617174F59F207B2C70' }
        @{ Path = 'powershell\System.ComponentModel.DataAnnotations.dll'; Sha256 = 'EA91F0D53EEBD584D37B90585AC2CF2B505ADD43FA6DB35CA080F60292019A03' }
        @{ Path = 'powershell\System.ComponentModel.dll'; Sha256 = 'B9F0BE76147BF1B3E0AF76F7C9508B58EF4B74AA286C09104402A5DE0F128075' }
        @{ Path = 'powershell\System.ComponentModel.EventBasedAsync.dll'; Sha256 = 'C3CC963C77FF9CB76352D6B7A76568D361601E0392828E58E387A5780A80D293' }
        @{ Path = 'powershell\System.ComponentModel.Primitives.dll'; Sha256 = '3BA1D1CEE741CE5BDB61889893526D181468E71C375683395C0A162747A37B0A' }
        @{ Path = 'powershell\System.ComponentModel.TypeConverter.dll'; Sha256 = '7B009FB532E7687A1721840561FB5A363BA71C6D2A4086C317834706A5CE47FE' }
        @{ Path = 'powershell\System.Configuration.ConfigurationManager.dll'; Sha256 = '6962E95473153E17282B31AFC8CD7CD9B957AF1F646B2B17496AA623D3C8054C' }
        @{ Path = 'powershell\System.Configuration.dll'; Sha256 = 'BF43DC34AF31D825F65F1E1B8CA1D23562D633C4D588960213D63B4A0AFC8DDE' }
        @{ Path = 'powershell\System.Console.dll'; Sha256 = '4E1DDC69404552E601FFFBD20AD234813D2E8FF857C5699BF032D2236C10929B' }
        @{ Path = 'powershell\System.Core.dll'; Sha256 = 'FDEC7FDA6D062C9AD5F36C2F553C6D7397CBC3CC3AC64429F79677CCF780AC3D' }
        @{ Path = 'powershell\System.Data.Common.dll'; Sha256 = '44967DC5D7F9AF25E76BBB357D43C43E88E7D04F8A47F4D70CB78CBDB59A4BEE' }
        @{ Path = 'powershell\System.Data.DataSetExtensions.dll'; Sha256 = '135C49FCAAF7A08F25754B312C5C43869D6AF1955E1C4386CB635E7ACDF82BA5' }
        @{ Path = 'powershell\System.Data.dll'; Sha256 = '3726BACE91CC2B580E96839316B1A71B24383392D415820267EC1AD21017F4CF' }
        @{ Path = 'powershell\System.Data.Odbc.dll'; Sha256 = 'D6868728AFB57F855BEB7DB7973E9D08AFE5A15A4788B43D42BD34007BC12A56' }
        @{ Path = 'powershell\System.Data.OleDb.dll'; Sha256 = 'B622E10CA35E845F1B6074E4C89E0F2ED99BDC19C7D359813DD33DDF724D9C7C' }
        @{ Path = 'powershell\System.Data.SqlClient.dll'; Sha256 = '61537C4EAED711B3024ED71F3215D5E6496E5A111024DB63D09C9F809E32810E' }
        @{ Path = 'powershell\System.Design.dll'; Sha256 = 'E9FC30603FBA296B0ED6CDC625077FCCD68E16F6DA9116D580F6AC18797D0F7C' }
        @{ Path = 'powershell\System.Diagnostics.Contracts.dll'; Sha256 = '20E6F1866F4304EF09C7F5ED14B2C8C66E221680E184E115B5FCB26AC47A5880' }
        @{ Path = 'powershell\System.Diagnostics.Debug.dll'; Sha256 = '1860A7C4B5C876AED0E21D8A8635FFBC174B8E171BCAF400B466B8C44D0AEFF1' }
        @{ Path = 'powershell\System.Diagnostics.DiagnosticSource.dll'; Sha256 = '0B2E41306DBF9C3EB019ADEC87F954A26283883F293035BC15263ABD1AF5975B' }
        @{ Path = 'powershell\System.Diagnostics.EventLog.dll'; Sha256 = 'A2CE6F93F1A2F97BA90EC7820659AE2F7C8284DE21B247BE410E749DC6635839' }
        @{ Path = 'powershell\System.Diagnostics.EventLog.Messages.dll'; Sha256 = 'D470A22E5CE06D35A86A8C7246B9DB81331C7D85476457C91D0981FF58D24755' }
        @{ Path = 'powershell\System.Diagnostics.FileVersionInfo.dll'; Sha256 = '8311B69E3B534B9D9377FF9CB287555E52EB098A81FB7ADD001EA87C5CADFA60' }
        @{ Path = 'powershell\System.Diagnostics.PerformanceCounter.dll'; Sha256 = '2392C1F90C403F6ABDBA8D703D64FAE348598493B19596EC34CBD9F69F7C926D' }
        @{ Path = 'powershell\System.Diagnostics.Process.dll'; Sha256 = '00451125B6A52B0F7266DF69EDC252EDF157EEDE4D1E049008F6C87903A0CC08' }
        @{ Path = 'powershell\System.Diagnostics.StackTrace.dll'; Sha256 = 'F77E90B3BD1F6F2AB54929884BA9FDD58911028A17B04790321309C35F09356B' }
        @{ Path = 'powershell\System.Diagnostics.TextWriterTraceListener.dll'; Sha256 = 'A46D57F9EB98BAB2E9BA99995804510052A60E48AE794836BC13DA1DD7BEDB13' }
        @{ Path = 'powershell\System.Diagnostics.Tools.dll'; Sha256 = 'E61D6CCBE36948D74EE980267079C95A8BD0C652FD72F9463E2112A2DB3671A5' }
        @{ Path = 'powershell\System.Diagnostics.TraceSource.dll'; Sha256 = 'D730F46782E39CB7786BE2B2F5EFC4AE89658528E8E88BED6AD597B5BFE0977D' }
        @{ Path = 'powershell\System.Diagnostics.Tracing.dll'; Sha256 = 'B400C4E3485C5F30335CCA5828481A7ED3BCB5CDEAC81734E536F741A4D382A8' }
        @{ Path = 'powershell\System.DirectoryServices.AccountManagement.dll'; Sha256 = '3C8CBBAA3EC0F4D0D834C2BA7FBFB602897F65872CA8B69D07626B7E6B8AD7D2' }
        @{ Path = 'powershell\System.DirectoryServices.dll'; Sha256 = 'E631F7C5358E9D63E31673C87FC183B71CD2F5EF3A0B50BC1E6972ED691E97C4' }
        @{ Path = 'powershell\System.DirectoryServices.Protocols.dll'; Sha256 = '5EB7082562E647315967F317B3C192DAA14306484A3C23574F6B7A86E0A818F0' }
        @{ Path = 'powershell\System.dll'; Sha256 = '12ECCB9FFBEA0514DE4EB577A4F44877C0E5C600C0D7BBA3074D2BBBD2CE852B' }
        @{ Path = 'powershell\System.Drawing.Common.dll'; Sha256 = 'A6CCFC1FF1135B1E6A66D2774B51D99FBBE4C1F095D8BAB28C4F75536AE74447' }
        @{ Path = 'powershell\System.Drawing.Design.dll'; Sha256 = '282FB3DC537B0B61DBB6559362B81A7CEFB4C113C3A36D64009C3F88ED60B6F0' }
        @{ Path = 'powershell\System.Drawing.dll'; Sha256 = '7C3BA349A048E276C2EBBFD5082D8B7365A6C2842574AE75F1CCD21893129AB5' }
        @{ Path = 'powershell\System.Drawing.Primitives.dll'; Sha256 = 'EE7109CAD0F34A8AEF17178E5631B22D4C8F403C75E93EB0E90B99208601C78C' }
        @{ Path = 'powershell\System.Dynamic.Runtime.dll'; Sha256 = '56A47A8980E6B4D1096430A859FE0784D8802AF21EDDBAAF315E2A872981F64A' }
        @{ Path = 'powershell\System.Formats.Asn1.dll'; Sha256 = 'FC8F775BE68EAF66218F8A87855F0A0229B75F14D2B23B50626960FE5FAA2234' }
        @{ Path = 'powershell\System.Formats.Nrbf.dll'; Sha256 = 'D98D794D87319BB4F73CE395DCD4941D843D2399435103BAFB3521D96524114C' }
        @{ Path = 'powershell\System.Formats.Tar.dll'; Sha256 = '1A3236F04162AE0DA8D30A1DACF6FC14D9CA87775706054539A8695FCE7E7085' }
        @{ Path = 'powershell\System.Globalization.Calendars.dll'; Sha256 = '8CB1409D038696E623E792942B1A8BDD709EF65B14F680BBEE1E262A52D485B7' }
        @{ Path = 'powershell\System.Globalization.dll'; Sha256 = 'F8C930E23D6D7A07426C06B1E88E464913D30B4BA5B272D300AF5F034890D46B' }
        @{ Path = 'powershell\System.Globalization.Extensions.dll'; Sha256 = '88F7BDFE8751BA0C95FE90A1FD8F52E05DB9843D7622DD0C6403F583B9343BB9' }
        @{ Path = 'powershell\System.IO.Compression.Brotli.dll'; Sha256 = '144A0EC128001CF2020CC36B5800C6A1FA885D717ECFEA7DAA47B0FF8788E79A' }
        @{ Path = 'powershell\System.IO.Compression.dll'; Sha256 = '92A1143812102CCF0AE959607E5588B000F94C998A38513EA847C8B16DA8C8DF' }
        @{ Path = 'powershell\System.IO.Compression.FileSystem.dll'; Sha256 = 'BD9A1ACA6130673A8AD3F206BBE0A8298A885C68FF4FE3C20CB782C293330309' }
        @{ Path = 'powershell\System.IO.Compression.Native.dll'; Sha256 = 'A7D49DCDFC75CB53F0081ACF436B075D9D88659B21C3C932B823FA9C8D67DC10' }
        @{ Path = 'powershell\System.IO.Compression.ZipFile.dll'; Sha256 = '8385B3771E15F9C56A6F2AAF2335AB50675B30978CB9522D528389ECDCDA2ED2' }
        @{ Path = 'powershell\System.IO.dll'; Sha256 = 'FFA15DD261756997686E17FC091FE0934256D6021C96E8E46550AC71B2C247B2' }
        @{ Path = 'powershell\System.IO.FileSystem.AccessControl.dll'; Sha256 = 'C6C73B60F3307FAC4913A08DE40741A23BAF757592862ABC6209BE4CB74B050E' }
        @{ Path = 'powershell\System.IO.FileSystem.dll'; Sha256 = 'B63B27D079825FE6F58FDA763C915E65086E48650EC99BE7E770406224831EA7' }
        @{ Path = 'powershell\System.IO.FileSystem.DriveInfo.dll'; Sha256 = '5C135E5ED6F6C9C0E718622FFCE3A665EF23D5F1A7AF3CA965A13DF68C203AD5' }
        @{ Path = 'powershell\System.IO.FileSystem.Primitives.dll'; Sha256 = 'E186EEFBF16884CFB040E001BD58468ECE1C76F6C9D8246F690E3B59648F9C8B' }
        @{ Path = 'powershell\System.IO.FileSystem.Watcher.dll'; Sha256 = 'C81D84C6494CC96F625794A47FB727A1EACA1872D99BE0EF00DB9F6FBB55962C' }
        @{ Path = 'powershell\System.IO.IsolatedStorage.dll'; Sha256 = '3757996A7599F62E78146B834DA8373952EBBFE79253BBF52BE14B2ACD626F5A' }
        @{ Path = 'powershell\System.IO.MemoryMappedFiles.dll'; Sha256 = 'C5EE882B15016A7D7710354C0906492BD50A5D656C229461F82388027C82F5D4' }
        @{ Path = 'powershell\System.IO.Packaging.dll'; Sha256 = '38F16C9FA5CD28FB15F59F8CB34B09C03C499ED6A2804A17CE9B5A0143F0F74B' }
        @{ Path = 'powershell\System.IO.Pipelines.dll'; Sha256 = '68F446678013540CDA26456BB6A4A91FB84AC8C5FFDF3E4E7B91A521BB9AAEF0' }
        @{ Path = 'powershell\System.IO.Pipes.AccessControl.dll'; Sha256 = '30925CF3FBF988C7A20FBD6EDCC6C5F58A28206290CF96E7FBAF82C953258C42' }
        @{ Path = 'powershell\System.IO.Pipes.dll'; Sha256 = 'A896701C7D471D51C61BD5F9826EEC71E83CE8E1B337BF4C14A2C7F1035A6B9C' }
        @{ Path = 'powershell\System.IO.Ports.dll'; Sha256 = '2E8C8D3FA7F84924CDB62190CC4CBB80ABF89A3369385948FABF4F4672616C26' }
        @{ Path = 'powershell\System.IO.UnmanagedMemoryStream.dll'; Sha256 = 'DF78D51B2EBCFA39C4265AC590372815EAD6535384C828D0EE88C745EDEB3C5A' }
        @{ Path = 'powershell\System.Linq.AsyncEnumerable.dll'; Sha256 = '3930814BAE5E88C7F30C8DD85564B2CFF58E8755C297F0CA84A13F678540B741' }
        @{ Path = 'powershell\System.Linq.dll'; Sha256 = 'CD6BBE66C7FD7145F0B65B81BFAD1517392F1F477052DD7E618304F93F7F3954' }
        @{ Path = 'powershell\System.Linq.Expressions.dll'; Sha256 = '6C15C9CB05F6077C0CC067AD02CFFD382ACF6F84C565040A53D3569862A53459' }
        @{ Path = 'powershell\System.Linq.Parallel.dll'; Sha256 = '5B7F493780502657696960D8CE4CC0E8E3CF72B6A4C262BF74E5F63FFBDDBD23' }
        @{ Path = 'powershell\System.Linq.Queryable.dll'; Sha256 = '90F6CE444E876295C7B7885DF73CB95FB5F101F45D81E6B4808433522249D2AA' }
        @{ Path = 'powershell\System.Management.Automation.dll'; Sha256 = '59DFF4693DDA77F09166BF2BF1DD982F8C6C826FA1E7379990CE985E9E8D2E4D' }
        @{ Path = 'powershell\System.Management.dll'; Sha256 = 'C9EDAD44357545A36E2D335FDDFA14F0E5F6CD1D356746D615E1821C6916222D' }
        @{ Path = 'powershell\System.Memory.dll'; Sha256 = 'A10265265F6E885E9D8518A88205722F4ACF2E386F42D9D74F6B1F3F2B18A10A' }
        @{ Path = 'powershell\System.Net.dll'; Sha256 = 'A488495275905172415BD37BE294F5988AC849288FE0483024070F24FDCCA656' }
        @{ Path = 'powershell\System.Net.Http.dll'; Sha256 = 'A86802733BA85DC875E7F9B28B341F55825DBBC36C19B497BB60556542B311D6' }
        @{ Path = 'powershell\System.Net.Http.Json.dll'; Sha256 = '7AB0009F2C4E217BA4C05C28329161778FA4DB8553A24460A76340F2FA02BC7E' }
        @{ Path = 'powershell\System.Net.Http.WinHttpHandler.dll'; Sha256 = '6539569D9CD70A3C1F2449377ED2FBEB58F8DEC950283D03B05DD6C8ADAA8ECB' }
        @{ Path = 'powershell\System.Net.HttpListener.dll'; Sha256 = 'D8D7C603CCBBC63610AF868BD4CD4BA7EDE316FE4EAB88866F518AE2A44107A2' }
        @{ Path = 'powershell\System.Net.Mail.dll'; Sha256 = '4C3B424B4322A8D6EB09AB24649FE32D3D4AD946CD78E6CD799E92744503B95F' }
        @{ Path = 'powershell\System.Net.NameResolution.dll'; Sha256 = 'EE940086B32E4DFE7EEB9AB7A6245959F63BD50860F75C41931722B60F02098F' }
        @{ Path = 'powershell\System.Net.NetworkInformation.dll'; Sha256 = '1023537F4B9CF59723B6A7D061BE706B59AC80C7836B50E6943C352F40ADE10E' }
        @{ Path = 'powershell\System.Net.Ping.dll'; Sha256 = '7D20C1194D1F1B024A1B3740A9C178C26E7FDF1CAE3C5015B6B73A3AACB422F3' }
        @{ Path = 'powershell\System.Net.Primitives.dll'; Sha256 = 'C18044686D2EFA7D22984125EFCFDBF932C8383E06844D0B1878D032CBFD8E43' }
        @{ Path = 'powershell\System.Net.Quic.dll'; Sha256 = 'E52288F87FC3F8EBF21EEE02B68B5BF7A7504227D0E179139D10C650A8955A8A' }
        @{ Path = 'powershell\System.Net.Requests.dll'; Sha256 = '42AF1B5AE55C3FAE55ADA1AE28290EEC1D4EEDEAC6E1EE265BC46A5847768F6A' }
        @{ Path = 'powershell\System.Net.Security.dll'; Sha256 = '9D4B29D62CC5A0C5CF5B622DF345E6F32A6031A6AFE67A62290738EF439EBDB0' }
        @{ Path = 'powershell\System.Net.ServerSentEvents.dll'; Sha256 = '215ABCB1552EBAF23B50FA492204F069B4AE03ADEEED362F737A40C155D919D3' }
        @{ Path = 'powershell\System.Net.ServicePoint.dll'; Sha256 = '64F1FB7910EB1ADAA5729B520655C7C31CAF6EA640485AE948E93CDC87C0F088' }
        @{ Path = 'powershell\System.Net.Sockets.dll'; Sha256 = '55A184B6561F7AE0513380F959929215248C6AC847621093465DDBC33C0FDEFC' }
        @{ Path = 'powershell\System.Net.WebClient.dll'; Sha256 = '1C377714E2EA354D03FCD520BBD2A22C5848399C338FCA66FFDE7B71B22DC7FD' }
        @{ Path = 'powershell\System.Net.WebHeaderCollection.dll'; Sha256 = '6FC7B01060CCFCDA9979363BEC66229A03E342425BEBA58180C9012691E402BE' }
        @{ Path = 'powershell\System.Net.WebProxy.dll'; Sha256 = 'B728DB2014ED489357A42A24071B17839717DAF3C7C8DE4CFDFB2F28E88E7C67' }
        @{ Path = 'powershell\System.Net.WebSockets.Client.dll'; Sha256 = '8642495131E01CB9538989AE621518054E486BCB1BD41E5CFACC3BCE4A815987' }
        @{ Path = 'powershell\System.Net.WebSockets.dll'; Sha256 = 'E6E13F50C3EBCE26D17228CDCA6A9CE34A176865E6149A5DE7C8244EE6DC131B' }
        @{ Path = 'powershell\System.Numerics.dll'; Sha256 = '2CE173352E1D6D6914651B47805EB2277730E983BD993B4C0622A2B653B93870' }
        @{ Path = 'powershell\System.Numerics.Vectors.dll'; Sha256 = 'F4415F2DF93E1BEDB1B2C3378B75C8568DB178C63E56BA67AA711C47F906484D' }
        @{ Path = 'powershell\System.ObjectModel.dll'; Sha256 = '953AB5669BCD9DE4D7567A0C857BFAA277A8B9DA1378AD67CE553BFD57137566' }
        @{ Path = 'powershell\System.Printing.dll'; Sha256 = 'DB3AA8A0DAAB89BECD05C29850CD5B386528B79CBC84558173A3B67AD59B1C7A' }
        @{ Path = 'powershell\System.Private.CoreLib.dll'; Sha256 = '7B82F62A60E1673863813DD78AF931A775BE0630570A377CFFA9E8CB9CB7ABAB' }
        @{ Path = 'powershell\System.Private.DataContractSerialization.dll'; Sha256 = '6FA8D05DF7DC4EA0B4D06B27E85FCD0F8C53DB5CF8EDEF02A277CBB72DD8E868' }
        @{ Path = 'powershell\System.Private.Uri.dll'; Sha256 = '3A816F1ADBF1DC23AE0DDFADDC90DE861BF7685CC675412CB8897DCAF148D5D0' }
        @{ Path = 'powershell\System.Private.Windows.Core.dll'; Sha256 = '64EEEFFA37C2810B21F086058743CDBB97F55D1BAA4103D79CC6851A03B13E18' }
        @{ Path = 'powershell\System.Private.Windows.GdiPlus.dll'; Sha256 = 'AC01FFB58C77E920C9972E2071CD6F02C06753F5E558EFCA713C0200A16157B0' }
        @{ Path = 'powershell\System.Private.Xml.dll'; Sha256 = '36FC8D389D292B53B0FE55976E952A8EBD8A33C0C33B5B7E1455A85547557F05' }
        @{ Path = 'powershell\System.Private.Xml.Linq.dll'; Sha256 = 'B7D9380C831687A35312BE2023A4C787D82484512D7DA797B4B031DF0AB47C54' }
        @{ Path = 'powershell\System.Reflection.Context.dll'; Sha256 = '77348B1863AE0D328E2EAA5A60828C5737325E086E95DB101AF2E9AC71C64A1B' }
        @{ Path = 'powershell\System.Reflection.DispatchProxy.dll'; Sha256 = '4324D13B77CC47DCA3FB6F48896FCCA018903D23BFC05FCFF0480439AEC2AF42' }
        @{ Path = 'powershell\System.Reflection.dll'; Sha256 = '0BE7176091316419631F5CAD813D822A4F4A001A419933796953C95D6836A47A' }
        @{ Path = 'powershell\System.Reflection.Emit.dll'; Sha256 = '582E623B47C20266F0183CDDE9C415D3A04DE9964C23EE7D24A78DD3284E5F88' }
        @{ Path = 'powershell\System.Reflection.Emit.ILGeneration.dll'; Sha256 = '53D18E07AFAD248E8FE29B5305538AA3E08390E27C0C076E0653A6E65A3529C6' }
        @{ Path = 'powershell\System.Reflection.Emit.Lightweight.dll'; Sha256 = 'FA236E451394EB1EB40370144C2E66E14C40475FE6599829B0FB63A41C1F9553' }
        @{ Path = 'powershell\System.Reflection.Extensions.dll'; Sha256 = '48F2C9DE2627ECD959DE7865997798023023387E75B1BD3582F2BC3C500EE36B' }
        @{ Path = 'powershell\System.Reflection.Metadata.dll'; Sha256 = '95D3BD90185AA432301921E7842D81AFE85675C6D1DE38DA3E54365B5C451D44' }
        @{ Path = 'powershell\System.Reflection.Primitives.dll'; Sha256 = '73F58C28EC11A0D19CBDACE576F9081B2CEB5B932EAC6374A2B3D7615E429BDD' }
        @{ Path = 'powershell\System.Reflection.TypeExtensions.dll'; Sha256 = '0F049910407FE74845D0EDCE44912858166CE1A38862FA14E96CD55E71E37625' }
        @{ Path = 'powershell\System.Resources.Extensions.dll'; Sha256 = 'ED7F572BCA970F99BC2E8464989F6EBE0E74EE5378D23AB30CC353A0BE8710C6' }
        @{ Path = 'powershell\System.Resources.Reader.dll'; Sha256 = '51B8B0BA05D342881134FD171EDC84227066951A6A2D869E318A4FF2E97B82C8' }
        @{ Path = 'powershell\System.Resources.ResourceManager.dll'; Sha256 = '38FF823D624A1FC805C0953D193558544A4FE3B81D551C47E64ACB10F9959F0A' }
        @{ Path = 'powershell\System.Resources.Writer.dll'; Sha256 = 'B771B34751FB01CFEC7D9F46DD969C157156B7781005810B864DA297EBC49119' }
        @{ Path = 'powershell\System.Runtime.Caching.dll'; Sha256 = '9E2653184637F4F81A9C5DF07C4C2CFA70C81DB5735A39304EC4629965D34ED7' }
        @{ Path = 'powershell\System.Runtime.CompilerServices.Unsafe.dll'; Sha256 = '5E4FAD5B6A6A8076AD7A3F8BBF9206DBD6251820B3025D25FDA17913E7E4C27C' }
        @{ Path = 'powershell\System.Runtime.CompilerServices.VisualC.dll'; Sha256 = '561EE870CD436B8AE3C0BFEBB6A8165FB92C2984B97DB76EA7C3F7493A0C7464' }
        @{ Path = 'powershell\System.Runtime.dll'; Sha256 = 'FA44E6E28F385224FF981086D9CA7AAD2C9F49EE4DE0152913EFF60CB4E25416' }
        @{ Path = 'powershell\System.Runtime.Extensions.dll'; Sha256 = '0AB15FCD8B45ED4182590EC5EF20855126F2AAF555EA2B83388BE12AD5B8005F' }
        @{ Path = 'powershell\System.Runtime.Handles.dll'; Sha256 = '80573A03543793559045A566636F7ED5B71E39807E4A6DD9D384BD7F8E9AF7C7' }
        @{ Path = 'powershell\System.Runtime.InteropServices.dll'; Sha256 = 'FB7675EFFF90E61538AECF6224D49CCFD48380F86C501B5D28AA2A2FDB15C4C7' }
        @{ Path = 'powershell\System.Runtime.InteropServices.JavaScript.dll'; Sha256 = '140B4212041600DF3397F7DCECB6913267F83D6B7EF413CA02EF8CE54B9F3526' }
        @{ Path = 'powershell\System.Runtime.InteropServices.RuntimeInformation.dll'; Sha256 = '06802C69F00BF1036E4DDB4B21DA6AE2462215983D27958B923743058165FB72' }
        @{ Path = 'powershell\System.Runtime.Intrinsics.dll'; Sha256 = '18AC610D391B464CDCA5CFEC0DA595D2855930E847214D28F243E63B6284E48F' }
        @{ Path = 'powershell\System.Runtime.Loader.dll'; Sha256 = 'B150D78E6CA4F639BCEF30032087C2B97399BF78A3B04838A75CAF9860756141' }
        @{ Path = 'powershell\System.Runtime.Numerics.dll'; Sha256 = '393A66A13F12217D504A863D38648916D096FF8142C63A9F941E9D92F1213711' }
        @{ Path = 'powershell\System.Runtime.Serialization.dll'; Sha256 = 'CA7A84FBBBE9FDFE4B4985FBBE220812D0D0EC96B2883C9EFED276A3E46B74E1' }
        @{ Path = 'powershell\System.Runtime.Serialization.Formatters.dll'; Sha256 = 'DB523647F12BC378EC03B73BC6EE2FE77B728476A6418FCE2D171019931D032F' }
        @{ Path = 'powershell\System.Runtime.Serialization.Json.dll'; Sha256 = '2D579B4DD31765870A3DCF1A97C1C1783FA125BE5A4D86631B700CD325CF31B6' }
        @{ Path = 'powershell\System.Runtime.Serialization.Primitives.dll'; Sha256 = 'B8DB22DB01FC8A90F380ED11A12E366DD6999F9ECB6A2780DFFFDFA2B82984E5' }
        @{ Path = 'powershell\System.Runtime.Serialization.Xml.dll'; Sha256 = '26CDA600B6EF06CA246F07501AED7E8CD0087A713227E4CB4326B4A0FD4C9EFA' }
        @{ Path = 'powershell\System.Security.AccessControl.dll'; Sha256 = '87496308C29F0441D7E6033A4E5808798CA27E6802A11A1FC09773637F1A21C0' }
        @{ Path = 'powershell\System.Security.Claims.dll'; Sha256 = '48DC8F0DF9978F5CD510DD70911591286126D58523C6947E528D793B5E59CF92' }
        @{ Path = 'powershell\System.Security.Cryptography.Algorithms.dll'; Sha256 = '5EC6E6025D07B3864888E58A867F7C1FE194D0E4C78E3999988BA30D4BC2799E' }
        @{ Path = 'powershell\System.Security.Cryptography.Cng.dll'; Sha256 = 'D9628B3D052EA6C9EDCE45EE113138BB4D5B5F650BF4385E09FEBDCBFDD2E42E' }
        @{ Path = 'powershell\System.Security.Cryptography.Csp.dll'; Sha256 = '69F745009D2D198DC7A3560EEAC0A56C4DC7F3BC2D826C2386206B971339B771' }
        @{ Path = 'powershell\System.Security.Cryptography.dll'; Sha256 = '582A43DC0D9D85D93BE75878F80DBF853648AFE906A3E823F41306E1FEC860DE' }
        @{ Path = 'powershell\System.Security.Cryptography.Encoding.dll'; Sha256 = '9A374E7BA73B59209E861D6A35BC3F3C70ADD40D0D5D8F3AB8AE345E4654605E' }
        @{ Path = 'powershell\System.Security.Cryptography.OpenSsl.dll'; Sha256 = '5794B3283E6232E2098A8EA054833B9F75B4AA66D2A4DB347C789847DA5F2E8C' }
        @{ Path = 'powershell\System.Security.Cryptography.Pkcs.dll'; Sha256 = '81B79F0057060F06F3E3D1FFBB69CC27D8B8332C489DB672A08B57BA48D8BAAC' }
        @{ Path = 'powershell\System.Security.Cryptography.Primitives.dll'; Sha256 = 'B16544504B4B7BB5C5A4BBC98B52C8BC98BD28825C9F4E134BE859D1A7FD37F3' }
        @{ Path = 'powershell\System.Security.Cryptography.ProtectedData.dll'; Sha256 = '8BD5DBAAB0FFF58826ACFE7F6760DD28F62CD74577AE2155CBBA263B099F589F' }
        @{ Path = 'powershell\System.Security.Cryptography.X509Certificates.dll'; Sha256 = '71550C081F0C5D8A3973694071E0E2B372209EE486837FF5F1C0B350E4D9C2C5' }
        @{ Path = 'powershell\System.Security.Cryptography.Xml.dll'; Sha256 = '23DD6068CCE06F9CD814CA0E61889090D86B33FA9143DADBAAC12F1DAB37C37A' }
        @{ Path = 'powershell\System.Security.dll'; Sha256 = '400FF0BB85FC86B736348DE9A7FB87CC57B8BCDEBFBD2175D031BDB1258C16AA' }
        @{ Path = 'powershell\System.Security.Permissions.dll'; Sha256 = 'E5D67D68C4612CE70BB854656A29A51CDF30A16BEE4192FFEEB55EF5014AC394' }
        @{ Path = 'powershell\System.Security.Principal.dll'; Sha256 = '586BFEB3393BAD206405CEE6BE047060F92B882FAFF6F797D69A3C58D385F0E0' }
        @{ Path = 'powershell\System.Security.Principal.Windows.dll'; Sha256 = '4B8B660722E2BBED36E6B616B8A893577292C6597B2B44A897701186324A61D8' }
        @{ Path = 'powershell\System.Security.SecureString.dll'; Sha256 = '20B733F978E51337BBD24C8D3413930DAA5423B0989D2716A39BE7D6E1273AD8' }
        @{ Path = 'powershell\System.ServiceModel.dll'; Sha256 = 'CF390C8379F3249937DA11DAD3A5BA88804A7453503A246BE01FC849B899653B' }
        @{ Path = 'powershell\System.ServiceModel.Duplex.dll'; Sha256 = '5E7D8985922C7D7D673D2D204C2F6D12E3F70F70D0E9FF15507FECD2026A8815' }
        @{ Path = 'powershell\System.ServiceModel.Http.dll'; Sha256 = '4DCC2F78343A4091466C2C6B9BDCD45FCC535651B6E012F3AAC6EA29D7C9F95A' }
        @{ Path = 'powershell\System.ServiceModel.NetFramingBase.dll'; Sha256 = 'DE65ADA16A37182AC3088C468578283722E66204A0255C863F3AC45B93A609EC' }
        @{ Path = 'powershell\System.ServiceModel.NetTcp.dll'; Sha256 = '69D2B3A3E78F1400105EA07449E56E7C75F22045A545FBD9FAF62F2336AD1BF2' }
        @{ Path = 'powershell\System.ServiceModel.Primitives.dll'; Sha256 = '44913DCC2CC6320C32CDDA578B41998B2207DF1FFB2FBFB3698A26AF230F2428' }
        @{ Path = 'powershell\System.ServiceModel.Security.dll'; Sha256 = '99EC51765CF53B36DC1064A48DB4C910EDB17C92E176E03B947E5E200B82F7D2' }
        @{ Path = 'powershell\System.ServiceModel.Syndication.dll'; Sha256 = '2743890528BE2D3CAC1A912D892A4BCA3F0D2C84D1329DC3AB8AAA9181C05702' }
        @{ Path = 'powershell\System.ServiceModel.Web.dll'; Sha256 = '2B9BAB8DAF88B3BE380E526753C144A8A3A727BF5C3F64C9FF42250A99F15797' }
        @{ Path = 'powershell\System.ServiceProcess.dll'; Sha256 = '09A9C7678B54EA931A7CC1CEC00A99DBDBCCD8CD81C07D96AC42358357A8AD4E' }
        @{ Path = 'powershell\System.ServiceProcess.ServiceController.dll'; Sha256 = '587BC9FA15DBF078D673C26DBFBC22B92C6F6ED83005E62046506D0E422D273A' }
        @{ Path = 'powershell\System.Speech.dll'; Sha256 = '2724C34C5459EBC0A01F721A49A841B43A82096647161749F5DCC028C3FDAD5D' }
        @{ Path = 'powershell\System.Text.Encoding.CodePages.dll'; Sha256 = '6A3D63C54BAED95D3C0BB53D379789C2FCD68716A65BB8DFE6606817D74CB54E' }
        @{ Path = 'powershell\System.Text.Encoding.dll'; Sha256 = 'B7F4B7E48F6740A37C493144D283AE8BE1EF8170A025A0E987016CA211491D7C' }
        @{ Path = 'powershell\System.Text.Encoding.Extensions.dll'; Sha256 = '86D526B20D8FC312BEF60211E373B3EF469ADD80B0579A5072E4A4038D927943' }
        @{ Path = 'powershell\System.Text.Encodings.Web.dll'; Sha256 = 'CFEE0310DAB851E6F2D668798AAE3D9A446B183B2DC3BD5F8F175C69E333C3B2' }
        @{ Path = 'powershell\System.Text.Json.dll'; Sha256 = 'A13F18C851AF3DCE1A1F050AC157D34F674184F103961F76D94D201CC3077641' }
        @{ Path = 'powershell\System.Text.RegularExpressions.dll'; Sha256 = 'C30FDE3847F9177FB9A10EEB45D9093F0A16DD4FCD0C4976213938FF449F4378' }
        @{ Path = 'powershell\System.Threading.AccessControl.dll'; Sha256 = 'B9D0723791982DB62CE37329DB3FA679CD0EA69AA7EEF4A6D1F6CE9513EB39E4' }
        @{ Path = 'powershell\System.Threading.Channels.dll'; Sha256 = 'F77110C4EDA9D9F9FB3D7C47E7E94D7B697B07914D5CA65DD445FE733D5382B4' }
        @{ Path = 'powershell\System.Threading.dll'; Sha256 = 'A924949795FED97DD698F80EC588F827732937D0BC0C898D7286D300C4C72E9D' }
        @{ Path = 'powershell\System.Threading.Overlapped.dll'; Sha256 = '9C71EC9B185B54B38919CCDC6F39A4F3E72D1593F1301CB02DFEEC06C96995AE' }
        @{ Path = 'powershell\System.Threading.Tasks.Dataflow.dll'; Sha256 = 'A5EA752F4A672F2A8F785C24CC6A8FFBA5EF7D857866187A2928B86DC40BC96B' }
        @{ Path = 'powershell\System.Threading.Tasks.dll'; Sha256 = '8683B1C24D8AF982534E89775427E3D81431B28448F0CB58C96F318F8791933A' }
        @{ Path = 'powershell\System.Threading.Tasks.Extensions.dll'; Sha256 = '4D3F69B10CAA688FEFF576C10EB3C43E8F90EEE85B9A76F4911C962B3916E3F6' }
        @{ Path = 'powershell\System.Threading.Tasks.Parallel.dll'; Sha256 = '3AE74663C9DF934D9F46E2CD15BB14FB7468CE6A9801225AD8F40B4102853793' }
        @{ Path = 'powershell\System.Threading.Thread.dll'; Sha256 = 'C6B77423D57788FFB7531003AA614A4DF5E3DBD7674E6F8DF0F60FC07CFDCEF4' }
        @{ Path = 'powershell\System.Threading.ThreadPool.dll'; Sha256 = '9C256F25F6F1B4B0A45C0EEA0C30BCD096D03161E98AC96B0600B5B9A143B41E' }
        @{ Path = 'powershell\System.Threading.Timer.dll'; Sha256 = '18587CF7F71AA6F2B3B9694B62887B75C470525A036D444CA2CFD8EA6706E4E1' }
        @{ Path = 'powershell\System.Transactions.dll'; Sha256 = '0FD1EFC22A77F3946EB6D98AA29A4CDAF865D0D2F96DDA323239C287E2132C71' }
        @{ Path = 'powershell\System.Transactions.Local.dll'; Sha256 = 'AB5D3B8D6DF086B0944FBB7BD63776AB76856E2B55CD0F82717F422B35EE8A0F' }
        @{ Path = 'powershell\System.ValueTuple.dll'; Sha256 = '3B563108990708E6B49A777757C95849026580E4D96B8604D4F0672F9D1190BB' }
        @{ Path = 'powershell\System.Web.dll'; Sha256 = 'FD29832C69A727F3FFAF77B47909B23D827461F3258C8E12B2AC11B834315C3E' }
        @{ Path = 'powershell\System.Web.HttpUtility.dll'; Sha256 = '7A23327B11E7CB58A96FAF66346EFC4BE67541143E60E3D4E4FB82890A9AB676' }
        @{ Path = 'powershell\System.Web.Services.Description.dll'; Sha256 = '43B382FE0B765CFAAAA8DD809C8521015CED8D4EC57D83BE1387E925C27BEF42' }
        @{ Path = 'powershell\System.Windows.Controls.Ribbon.dll'; Sha256 = '86ADB55836FF0026FFC468A74885099BFCEC7BEF4B73FDD7407A61F84EB54D80' }
        @{ Path = 'powershell\System.Windows.dll'; Sha256 = '0914FCED5556A243D8B6FCE14615A6B98376D5DBE8592DC53F4423316124570E' }
        @{ Path = 'powershell\System.Windows.Extensions.dll'; Sha256 = '771E578A7C6877116BD06EF3B0496BAE8310AA5899DF37F6CF6EDD6F85B575DE' }
        @{ Path = 'powershell\System.Windows.Forms.Design.dll'; Sha256 = 'E5EB19EB82721B0C47B46E1B50C17AC3F7B3E6B5B97824B2F462AC732D846664' }
        @{ Path = 'powershell\System.Windows.Forms.Design.Editors.dll'; Sha256 = 'A2B6FE704E70C964F05BF5E88FF8CC990BF842386E919BD489469B8AB73C2DA1' }
        @{ Path = 'powershell\System.Windows.Forms.dll'; Sha256 = '08F9F101B64ECCD91ECBB6BC934CD038E71E607E0FC0125B514DEE32329A2327' }
        @{ Path = 'powershell\System.Windows.Forms.Primitives.dll'; Sha256 = 'E12CE35C1EF51FC6C79C6352FE644074FBBE16541405ECA54D1D55A8954EAE5F' }
        @{ Path = 'powershell\System.Windows.Input.Manipulations.dll'; Sha256 = 'A28F2BF2F6493CC564C7AF769228CDCB020402D34647D1BB5DB43F5AB229AC85' }
        @{ Path = 'powershell\System.Windows.Presentation.dll'; Sha256 = '147746A8FC4318AAE94A7D6E2D87240FB83548422553F72367B9A076EE19DA0B' }
        @{ Path = 'powershell\System.Windows.Primitives.dll'; Sha256 = '15E7A66DA611891C76E1925C28B79CAAE70FF6B0B353E195A7AE54DC588B3E9F' }
        @{ Path = 'powershell\System.Xaml.dll'; Sha256 = '2863F99A9B1B7757613C14FF0F545847E2F2C14335DC1F9192190B57C831AA40' }
        @{ Path = 'powershell\System.Xml.dll'; Sha256 = '88B8B41AAFD4EB70C5C5400BEEDDB22EA8AAFE9FD482BDDCB8D440BA92060CB1' }
        @{ Path = 'powershell\System.Xml.Linq.dll'; Sha256 = '8D66E68178A52A7549782CCC4297D1A4B5F9D033F33F0DCE837153D63BE142BB' }
        @{ Path = 'powershell\System.Xml.ReaderWriter.dll'; Sha256 = '95D35BA7DB98493640352EA4E3D868A0689CB6E4B2EAAFAA3AF54D7432A6DF1E' }
        @{ Path = 'powershell\System.Xml.Serialization.dll'; Sha256 = '7E603BCD62D56C8ABE4C85A7D255AFE0F6E48FF665B70DA681D75E7365F95CC8' }
        @{ Path = 'powershell\System.Xml.XDocument.dll'; Sha256 = 'F63F78D2A2E7A629FEC20ED2C4133A1C909F30405A8A708067A8A19B5F19BA18' }
        @{ Path = 'powershell\System.Xml.XmlDocument.dll'; Sha256 = '1F86C1964BF9EC47BEA3B496BBED97B570A81EC3E8F1CE9E67AFE041F61DCD92' }
        @{ Path = 'powershell\System.Xml.XmlSerializer.dll'; Sha256 = '36873F185476744D3D9B459010551498762BB1DAFAA29304EF7B5A9F4275BD64' }
        @{ Path = 'powershell\System.Xml.XPath.dll'; Sha256 = '34B89EF7D42291616B45F4BAFF40DB7B2A2679AD377B85F17651252A0211F8E0' }
        @{ Path = 'powershell\System.Xml.XPath.XDocument.dll'; Sha256 = 'C6835F4E291A758C6D67DA2EF6029DB0D0B5FEC1ECEBD949E484D79E022ADA5C' }
        @{ Path = 'powershell\ThirdPartyNotices.txt'; Sha256 = '75E87B225C91D26C0CCB141C7895D9191CD5E8C376BE3629B237D1B375372453' }
        @{ Path = 'powershell\UIAutomationClient.dll'; Sha256 = 'C5EC5573B3937351A6B8CC0820F4E3A58F54DD5D78558CB0E5D8467478E0571A' }
        @{ Path = 'powershell\UIAutomationClientSideProviders.dll'; Sha256 = '3A97BFF0664E2314B936EF667C9B977E1C539AB3EE0A92682F7F19E1BE4BF5FA' }
        @{ Path = 'powershell\UIAutomationProvider.dll'; Sha256 = '2414E4A3BBEB7C37AA3F4A3C567E44618F5B0CEED1BA4728743DCA0B5ECD0B34' }
        @{ Path = 'powershell\UIAutomationTypes.dll'; Sha256 = '908875264AF4C86BA43419548290B67DAC43C79C99ACF8D8FD24B3D6BFB6EF03' }
        @{ Path = 'powershell\vcruntime140_cor3.dll'; Sha256 = 'AFA0E9A7E534941EB5B982187173DC27FF21397A4F66E49F8BCD946E5102B203' }
        @{ Path = 'powershell\WindowsBase.dll'; Sha256 = '2225634026DB49C63B10B77770861E7525798B33FC048F945D0DA79B79ED2FF9' }
        @{ Path = 'powershell\WindowsFormsIntegration.dll'; Sha256 = 'B858DC1AAEF7184931EEDE391EEA8356007D7962BA1C1B1FA32BC0F58F6760D5' }
        @{ Path = 'powershell\wpfgfx_cor3.dll'; Sha256 = 'E0B091A5ACCEF4E9E8D894390F62F8705659971A40B3E08101A4E99C7D39BA68' }
        @{ Path = 'sqlite-tools\sqlite3.exe'; Sha256 = '3627C4CE2632949EE6D795C92E0A33F68FB30235F0A55A7719F0636414D8E1D3' }
    )
}

# SIG # Begin signature block
# MIImKwYJKoZIhvcNAQcCoIImHDCCJhgCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCCLEmPcCzMyQhbe
# RUJFEjYobtDcndGovVz3QTCc5EgXR6CCDW8wggZyMIIEWqADAgECAghkM1HTxzif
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
# wZislcdCZuS6MYIYEjCCGA4CAQEwgYwweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgM
# BVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIG
# A1UEAwwrU1NMLmNvbSBDb2RlIFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBS
# MQIQBof4ljXihJpmCqqt2mhAWzANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3
# AgEMMQowCKACgAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCAt78k0t9Hu
# Vemthbl4mcgybgRupvhXKTMEIQQAerdbnjANBgkqhkiG9w0BAQEFAASCAgCIJ31W
# wqA6BHBNW+dmBi7wsSL11koEjwmcXDcpFaTV62F4TuGp6Ljf+zhtfM6Vn+/VImVw
# S/mOriSg4XiPZcfNOmbVSq2XPh6uvAa0PfzXJ9UFtRp0SM2VH+yELP/gY3HbcFnK
# 8T9UJafBniG6NXeP/f/y2OrB/C+tXdEUkDmZgbHRBIElgAQ2Y5kBFr5wfNNknRwx
# yQjzKtDpxw7B8YZHdx2MK87vvpyYatPjshzKmdJbv2rayPazx0luUQZd5guKZUPo
# 1SlIAYQm4lWBboaXxyF5luCa1T78gMlCw9Q/KtABoFZ7wrj3F+zeR9gcuF+hfusa
# 0dznm8dfMPY3CWbd78oJkH6wu+lYXEUWPw9fgQbZBGbocKnSLHOTxxfYoaNkde5O
# Yg0dVzBVtOwsUxwcIhm7f8YxS9Iqrg1Tsgv4mrehneGrn68mGHJ+kLwmBC84um66
# tcNPhHhnBq/wwlUeu7Gm9hkwC+K7IVg7YgKOhINGlRbfRBCyroC07gGZajenRvgw
# iKHO2V6NzpdcCQxtoQuqqh8pCXzPbsnsLB3CGHBimRQyG7/ZHarur2idHn6GKsqq
# nAxslNrvyAjwqgByp+Yhe1Eax6UOgV15fGKP5MwDK0EMwtATu8+CsRqDaTtA/yw1
# Y7R2zr9+VVZGjZ6avyyfrCHoadksTzfZR95kj6GCFM8wghTLBgorBgEEAYI3AwMB
# MYIUuzCCFLcGCSqGSIb3DQEHAqCCFKgwghSkAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEIDFX1b051mPabqMxmzLeDlAznZNEt5aTu89tZZieh2glAggrFDGBpFsS
# RRgPMjAyNjEyMDgxMzI1NTRaMAMCAQECEAdKcRljRKGOzNwRLkBi5pCgghGnMIIE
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
# wzSPOzGCAlcwggJTAgEBMIGGMHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhh
# czEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMM
# JVNTTC5jb20gVGltZXN0YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4Y
# AYRyuFzajuMwCwYJYIZIAWUDBAIBoIIBYDAaBgkqhkiG9w0BCQMxDQYLKoZIhvcN
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIwODEzMjU1NFowKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEIJDs
# FvMFB/3Fq4jdGWx77zNXRO8EBDI6iGxtPfanDE5LMIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIESDBGAiEA1bvXMClvQUeR3WwR9XUofaLCifmZagSqawTbLL0ZjgwCIQCB
# wZbttrf+E/EgRggQ8wXN3289OIYxHXSOwtAVD838wg==
# SIG # End signature block
