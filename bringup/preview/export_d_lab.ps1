[CmdletBinding(DefaultParameterSetName='Preview')]
param(
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^iq_cam0_preview_([bcd]|test[1-6])_bit_(lab|test)_r[1-9][0-9]*$')][string]$RunName,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [Parameter(ParameterSetName='Preview')][ValidateSet('B','C','D')][string]$Preview = 'D',
    [Parameter(Mandatory=$true,ParameterSetName='Test1')][switch]$Test1,
    [Parameter(Mandatory=$true,ParameterSetName='Test2')][switch]$Test2,
    [Parameter(Mandatory=$true,ParameterSetName='Test3')][switch]$Test3,
    [Parameter(Mandatory=$true,ParameterSetName='Test4')][switch]$Test4,
    [Parameter(Mandatory=$true,ParameterSetName='Test5')][switch]$Test5,
    [Parameter(Mandatory=$true,ParameterSetName='Test6')][switch]$Test6
)
$ErrorActionPreference = 'Stop'
$variant = if ($Test1) { 'TEST1' } elseif ($Test2) { 'TEST2' } elseif ($Test3) { 'TEST3' } elseif ($Test4) {
    'TEST4'
} elseif ($Test5) {
    'TEST5'
} elseif ($Test6) {
    'TEST6'
} else { $Preview.ToUpperInvariant() }
$grade = $variant.ToLowerInvariant()
$kind = if ($grade -in 'b','c') { 'test' } else { 'lab' }
if ($RunName -notmatch "^iq_cam0_preview_${grade}_bit_${kind}_r[1-9][0-9]*$") {
    throw "Run name must identify the $variant $kind export"
}
$candidate = @{
    B = @{
        run = 'iq_cam0_preview_b_cdc_r1'
        manifest = 'C1C28FD871E27533C6ECD3EDD1F177997B2C68BF5E49DA5A99BD3115F3B28CA0'
        result = '671110072DE962EDDE2F1A4CC8352DF5D9FE8E2DB8EFA5292DD5DA19A4F3927D'
        routed = '06D8227D0D2D82E3898587460256BAC745C96E89DBF5E4BFE9CB7DC9BA725ADA'
        timing = '427537A29ED8427D5CDEF0C034873EC92F50B9126EFB1A7710EB12208CF7DDD3'
        exceptions = '2126660A7506CB7D3B84E926B7EE95FB0FFDD5FDFB8A4CC6E520B7BD5B6D3EAC'
        sim_manifest = '6A8343DC7366772A942F3107D07F91A36E6768A92EFDE5702D13BD8DD1BBCF9D'
    }
    C = @{
        run = 'iq_cam0_preview_c_cdc_r1'
        manifest = 'E29DAC2F4DC36F9BBA5AB25459D2F4D98F6F822BFDBF4A6E647358465185712F'
        result = 'D6ABA72B63112A2EF93FEA9F19BED25F47DD7C2C910B071D66F6BC4B8F007E07'
        routed = '5ED2E25A47612CBCEB40998714FBAA25FCA323C85AADE3D595B6AC3E7E18FD4B'
        timing = 'FC4BC297C9CC33B666AC9CFE39CD165576F8F492A918F5781B5934405C261853'
        exceptions = '2FDB6E3FFCD685339433129FEC7A57F7AE2AE46A5AEA7BE6E7B9F17563C10B56'
        sim_manifest = 'CB87632E68B69941D639DFD1ABE63F0F3D4449EE7A2DFD56BC7E41620F23AB60'
    }
    D = @{
        run = 'iq_cam0_preview_d_cdc_r4'
        manifest = '32C635256E56042D8A8A5BD98EC06B9E427815AA02642A8CF38C41EB6F958633'
        result = '13176C53EA915F0D13BE4AFF9F050D07F8C6F794E796F7E9C6DFCED3F5A53178'
        routed = '76E27FEFFA2675EA58ED9310AD1F8E258FD0BA31C3CF68425C6333F5F1227E72'
        timing = 'F513B8403E70821E5D54B5583DA7EE4324794360E6B0FF294348A8165594BA28'
        exceptions = 'F27070CA4A127A69C3DB4B14C80E82CB7C321AA578E33DD74D37CCB7C249B441'
    }
    TEST1 = @{
        run = 'iq_cam0_preview_test1_pnr_r1'
        top = 'hdmi_test1_top'
        diagnostic_tag = 'TEST1_HDMI'
        manifest = '618696C6F90C6166EAAF6F39AF7E1C486C50500620F27A493A3BA177F449E54B'
        result = 'A0412402A8463DDB8AB7DB7068FE3CCC592CBEBEBF1245394CC557ECB29AD18B'
        routed = '4A750DC31CEBB21C6FADFFEBB53D1859F4495173513219F8A6953A5D47DA18BC'
        pins = '0810CD612F30EE1C3A6F7C96B8A5BB4BE4C32401A36A9E9245D8FC936C2DE5A8'
        timing = '1732198AC9165A6C5E0D0034AAD5D0326741182A70AEF37518C8F2C9DEA38E71'
        exceptions = '0ECECC90BE04320E7A7CC2C9D87A2BEF6B051B20DAE9A4E0972C2D4CC43986C7'
        reports = @{
            'console.log' = 'C925A7B8DDDCEBDB95F0FBC29D18A9A32069EB42082489AE1864E7CEEA3302B3'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_clock_summary.db' = '39C5169986F15982F06F85DE70D41B23BB7CA0F7DCAD27E1A2A0CD4D5E6D9A71'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_resource_utilization.db' = 'E4F157609D00031AC6D07AC9E7D96B85D7AFD099D989D2C72255959744C9D97F'
            'prj_tasks/pnr_1/report_timing/report_db/check_timing_summary.db' = '5010133F929C648ACA9B1F203054CE8D52333ED7B75BFC4EEEB2FC3F816BAC9D'
            'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db' = '002A420353B074E3D67A3EC2D447580A6A63B2568270FA6DA33E0C714202E1CE'
        }
        sim_run = 'iq_cam0_preview_test1_sim_r1'
        sim_only_inputs = @('GTP_PLL_E3.v','hdmi_test1_tb.sv')
        sim_manifest = 'ECE42241F85D2BB50C0BA6F4FFB57770969B03DE47796EDC66923B79C8954C89'
        sim_reports = @{
            'result.json' = 'B24EA422A520FF97BD9D917269B2AD32C25DE0F440AF49A7F12A235F93B0EE50'
            'compile.log' = '04187FBDA73DCC1904802FF063CBA7E86719A71B6D9688042CCD8A010DADE4F9'
            'simulate.log' = '9982BEE08F310346734D7FBB7AD94A1F96A2DC3AE07CF75E8592FFBB83B21586'
        }
    }
    TEST2 = @{
        run = 'iq_cam0_preview_test2_pnr_r2'
        top = 'hdmi_test2_top'
        diagnostic_tag = 'TEST2_RAM'
        manifest = '3576ED6197D07063545567D83528CE8478A4A9BDAB2E6E8525BC49AF8C13EAB3'
        result = 'CA893397EA5810542F67C7BCC5A4ABFC685D7CAD8E4D26083D49475420E8EE6A'
        routed = 'DAF26F17DBA56A7BD3049D62DB5BB854F5FC4711821D575A4E3707CA98E90A75'
        pins = '0810CD612F30EE1C3A6F7C96B8A5BB4BE4C32401A36A9E9245D8FC936C2DE5A8'
        timing = '31E99236B101DB70EF568765ABE0A10C1FF73211DBBDAF77C2351975B57CB53C'
        exceptions = '0ECECC90BE04320E7A7CC2C9D87A2BEF6B051B20DAE9A4E0972C2D4CC43986C7'
        reports = @{
            'console.log' = '963AC392DD0A29FB021AB5863618FC03F1CBA7EEBAA4EC5B0ED92CDA94447343'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_clock_summary.db' = 'B468714B4E637202D5AD7C83EAA46CFF881CA1FEE9AC66969C19B8DE722E255C'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_resource_utilization.db' = 'C3CDA7D6BEF1A157C11D92FA6078C9A1F40D8841896C569A668476E887DDE4D3'
            'prj_tasks/pnr_1/report_timing/report_db/check_timing_summary.db' = '5010133F929C648ACA9B1F203054CE8D52333ED7B75BFC4EEEB2FC3F816BAC9D'
            'prj_tasks/pnr_1/report_timing/report_db/report_clock_network_slow.db' = '42D06A2933C0B9F620157ED1FE8940B710A495CEF24F61D74478192562828C42'
            'prj_tasks/pnr_1/report_timing/report_db/report_clock_network_fast.db' = '8DA7662968ED0021576B8984E8A58CAD440850A1A72CDEABCDA18179D0377F7F'
            'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db' = '002A420353B074E3D67A3EC2D447580A6A63B2568270FA6DA33E0C714202E1CE'
        }
        sim_run = 'iq_cam0_preview_test2_sim_r2'
        sim_only_inputs = @('GTP_GRS.v','GTP_DRM18K.v','GTP_PLL_E3.v','hdmi_test2_tb.sv')
        sim_manifest = '1C0F967AB12D9DE26802FBDE73C177647B47AAA470CE57B9580063B098D6A959'
        sim_reports = @{
            'result.json' = 'BA8715E8D588B246248F8A4D4321B9835F9BF555438DFE3E6F3FF062F4352A3F'
            'compile.log' = 'C147BB474A675BB1F18ADA15893C731EF0BDB294C13E597C94D63A0037D05987'
            'simulate.log' = 'C883D9E4F45B0892F8FF5E1D3CE86483AA153C2B769F9477B86BF7D7EE47AEE0'
        }
    }
    TEST3 = @{
        run = 'iq_cam0_preview_test3_pnr_r1'
        top = 'preview_top'
        diagnostic_tag = 'TEST3_OV5640_BARS'
        manifest = '6A8298287DFC3BB0FD70C9208B1EB2CEB12F709D81EA5E19092FBC76AE6849F4'
        result = '5DE8D8C9192FD5037C3934656D68EAFD3A3FD7616EF4C8A15F98E0E157E4D7EA'
        routed = '11B01C688ECB35FA83F8E88B08283189F59CA4336D8CD6C84AF0C2F67A3EA92B'
        pins = '374964EA61323F094623D96F888272872D37C4D538C297A13C1ECFC5D723E5F4'
        timing = '568D827781245F96212F9B8847A32A2E8D09F783C500F5921D35643BDFA8ECA3'
        exceptions = '9421E783EBB109EC873F5561195F625FAF9A0EB7C5717EBC9AFF074C49DFB5C4'
        reports = @{
            'console.log' = 'BA3F768ABF77FA5729C45287D1CA395CED15429673B5AF0C15802BEED85E7EBB'
            'prj_tasks/pnr_1/place_route/run_place.log' = '15CAA032BB0457AC6344013BF84775097410C6A5ADE0ADE1E78CA042F4F77261'
            'prj_tasks/pnr_1/place_route/run_route.log' = 'DAEDAF7F6C8D2F24D3BCF0F8692663476ACD64C45515A25221C34076C9AE02FD'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_clock_summary.db' = 'DCD8916D756DB6CFCDD8BBA9C821D62C2461EE9F7287913DF5A780D586E9A98C'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_resource_utilization.db' = '62997455EDF078FAAD9F5A747175173344BD60523661B5B2013867F8AEF0BC31'
            'prj_tasks/pnr_1/report_timing/report_db/check_timing_summary.db' = '8324EDB3A5CB9A12F989587F815B8AAADEC1E2B726A877794B8355DB694F0D06'
            'prj_tasks/pnr_1/report_timing/report_db/report_clock_network_slow.db' = 'B10269E9262187CD54F3E07F45701226DDAE077736CE34DA87CB0F99D1C0FFA6'
            'prj_tasks/pnr_1/report_timing/report_db/report_clock_network_fast.db' = '95955E632612A80A8D7E76281DAF83B15D338BC564DB8FF50608A519A77B0E53'
            'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db' = '66A1B97121D9464F2CD7A0EFE57ACA33F78EF20B54DE94A2E80E2231F50654D5'
        }
        sim_run = 'iq_cam0_preview_test3_sim_r1'
        sim_only_inputs = @('GTP_GRS.v','GTP_DRM18K.v','GTP_PLL_E3.v','ov5640_sccb_model.v','preview_top_tb.sv')
        sim_manifest = 'B0173DF8B8F46E6B269E4C22D1718FF6A94628BFDBD05E7B406045CFAFD5DC49'
        sim_reports = @{
            'result.json' = 'ABFB3630463695C341CEC5E7FDA2F06F951A0341F8686F11F8655CEA4B78AFAB'
            'compile.log' = '4ED175FB27B02CCCA1370CE77D8C942B904AD508CB642BF832C925BBBD60B7E3'
            'simulate.log' = 'AFCAD3DE7F3646397665D50D362AE4FE83EE900EA0C665414327C1C90F27E464'
        }
        init_run = 'iq_cam0_preview_test3_init_r1'
        init_reports = @{
            'input_manifest.json' = '22A90CF5D91D85118B2D2EF8F3268393E8353FC3203114B1BC59AD3485DF3E9C'
            'modelsim_manifest.json' = '2D0DD5F515728810010A9D1F4F46BFEA942A40F3BF26EB1FBD45B3346FDDBC70'
            'modelsim_result.json' = '9DE705743167325503CBD72DAABFB3459C70413F052EDF224B29A2161570745A'
            'sim/behav/run_behav_simulate.log' = 'D6E5D9C851A87E44E9831A87814A400985CFBF1C3BAB18AFD3D22AF053DE146F'
        }
    }
    TEST4 = @{
        run = 'iq_cam0_preview_test4_pnr_r1'
        diagnostic_tag = 'TEST4_OV5640_COMPARE'
        manifest = '784475AFD98357204334342F624843142BDF96C463E93FB3A18628F3BE7AEE9F'
        result = 'A2225DABD87F2467140731D88BE2F4928EFBDE94AD8568C49CFAD27530FA0487'
        routed = 'BC90CF84075D03FC040F0E7AF3BBE61C2957A0D67B2AC4B01BC138A5CB361102'
        pins = '374964EA61323F094623D96F888272872D37C4D538C297A13C1ECFC5D723E5F4'
        timing = '52C63977C149D230D54EBB72770C5BCEFC0FE845784668FB8DDBB616A07A7943'
        exceptions = '84034A391FC1316023AC4FB9CE0BCD01EF59C67F2EBF2C3908E5CBFF7709B331'
        reports = @{
            'console.log' = 'FFD3BCE8687592029B68BD68AEE513C417A6836A02433E17B48745514F4C57A6'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_clock_summary.db' = '40D87AF839DC6821249B33F1C9AA8008C8B953A0B56A658DF42AFD886ABC1F63'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_pinout_report.db' = 'ADBDAD8BA4DD93C7CB45742F03770B521CE204CB36D118EE17D2B3140FB0E192'
            'prj_tasks/pnr_1/report_timing/report_db/check_timing_summary.db' = '8324EDB3A5CB9A12F989587F815B8AAADEC1E2B726A877794B8355DB694F0D06'
            'prj_tasks/pnr_1/report_timing/report_db/Input_Ports_Setup_Hold.db' = '8CA448212C282FFAD047998CE78BE66C3E0FA02AD33919634C8A8BDFCA80E98E'
            'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db' = 'B9616DFD4E3716593BA2A4DBDE783849937FB09DE957B3D59FAD6DA953F22FF2'
        }
        sim_run = 'iq_cam0_preview_test4_sim_r1'
        sim_only_inputs = @('GTP_GRS.v','GTP_DRM18K.v','GTP_PLL_E3.v','ov5640_sccb_model.v','preview_mode_tb.sv')
        sim_manifest = '44E98ABA64DC04F1BFDEF5095B4E866211BA0FA4CFFC76A3A7AB2906CD9AB014'
        sim_reports = @{
            'result.json' = 'EE8F3AEB58818522B172A2030E0E889DBC185CD27AF4A6FB402498E01806A00E'
            'compile.log' = '9086284FD398D25165C8180C7A78A37A9C9E1C99414FA93FC36DB26F13DD529A'
            'simulate.log' = 'E440B21B806930518160771F87C505AEC9C9BD6E6CDD9E880A76B6E684061C63'
        }
    }
    TEST5 = @{
        run = 'iq_cam0_preview_test5_pnr_r2'
        diagnostic_tag = 'TEST5_PAGE_CHECK'
        manifest = 'E84E5A9197F0E4B5381D56E25146B972BE6D8B86AB087E2A2C406FAFC9D83507'
        result = 'D89A0857ABC97C03EAF16B27FAB719CFAB93AC2A2837BD3BAA3FC60E71AC73BC'
        routed = '2BF92135B65F7636D08CFBEA85DA771FC1B9F51B107A00940416CFB202BB1FDC'
        pins = '374964EA61323F094623D96F888272872D37C4D538C297A13C1ECFC5D723E5F4'
        timing = '6FBFFD0C359885970E6226F5A1EFA65826012C98EC73609D8EE7B576C21628DB'
        exceptions = '58F3E4D2F0E242FEE4361BE4236092414A797E52B8ED0BCBF9825B8AAB01D6F7'
        reports = @{
            'console.log' = '3D2C844F1CEF885836021462A6ED716ED309525B4557A3F0DA8DFF7D01BE2D9A'
            'prj_tasks/pnr_1/place_route/run_route.log' = 'FB4E8BEF9D4FFD11AD231D272A9DEEB11303A6FBAEE100140D0E21A385C808DC'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_clock_summary.db' = '0F2984DD721DA76A198D845A53E3F2336C6340DE03CC727F7688458F3ACD97E5'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_resource_utilization.db' = 'E533F2DB401E9D0BA53C379C5804C96C2359E8B47B24BA4410E9A328C9B50B20'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_pinout_report.db' = 'ADBDAD8BA4DD93C7CB45742F03770B521CE204CB36D118EE17D2B3140FB0E192'
            'prj_tasks/pnr_1/report_timing/report_db/check_timing_summary.db' = '8324EDB3A5CB9A12F989587F815B8AAADEC1E2B726A877794B8355DB694F0D06'
            'prj_tasks/pnr_1/report_timing/report_db/Input_Ports_Setup_Hold.db' = '135BAE81893601BB95717D938E1FB4EA1CE5DC0B009D594040906693473F517D'
            'prj_tasks/pnr_1/report_timing/report_db/report_clock_network_slow.db' = 'E7BF75923CA4C3D2981FE26CF510C6DACEF53B1357FFB8543514281B72736424'
            'prj_tasks/pnr_1/report_timing/report_db/report_clock_network_fast.db' = '739C2ECE6D1FD290FC89CCE7DF9F3B55A92593A47381E902E6B01051B9472EAB'
            'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db' = 'D940D13A5D9D25114CEBFAEDADA8F0142B8A324428EF602DEE215CA58984DA4D'
        }
        sim_run = 'iq_cam0_preview_test5_sim_r2'
        sim_only_inputs = @('GTP_GRS.v','GTP_DRM18K.v','GTP_PLL_E3.v','ov5640_sccb_model.v','preview_mode_tb.sv')
        sim_manifest = '7C3D0139B8883D322E514E1F97C1ECEFA99ADE1CBF577895AD673E7816EA52A6'
        sim_reports = @{
            'result.json' = 'C17B606C16738ADD4861E91280EDFEE948ED3636AF3B6C7ACFF42C3A89322994'
            'compile.log' = '3C4A9E467BCF5BA117268D3C9A06FC2FDF468FB6DE7794C9863A65EFAA6C9EE0'
            'simulate.log' = '6C216BAD777D5D2F0B1F658AC41E63A15C4B7CF5F8B7EED44519E986AC5B7A8B'
        }
        unit_run = 'iq_cam0_preview_test5_unit_r2'
        unit_reports = @{
            'input_manifest.json' = 'F7B4B2E27D7044BB83593D3D31C3A330AB054714293253798F0083A03963252D'
            'result.json' = 'CFEF2FE99786C23F405B9A29EFE82C572FCF644802E3FEE5A9D718BA0BC100F7'
            'compile.log' = '6EF7E830B8C47BA58C0AFC6CD230B7FF9DA7C0D6794BED16CFB9B35644CEC89B'
            'simulate.log' = '4F8D6210524F193E4EA3192CD3481A0B225C7C27A0AF9B69DAA750D817C19DC1'
        }
    }
    TEST6 = @{
        run = 'iq_cam0_preview_test6_pnr_r1'
        top = 'hdmi_test6_top'
        diagnostic_tag = 'TEST6_RGB888'
        manifest = 'B87596675A90856501A1C92C0750395F636689406292997BDA4195FA257AB23C'
        result = 'CCE9333F74782C8D440EC9528B0EA106AB71CCA3C908AC6721B8E687EA1524FA'
        routed = '13DFD1ED78BCD0EEAFE1665B873C2C61BDF9CE68D6536972D1C2E904FAE59CEF'
        pins = 'C189F065022706F056F9285FD8F5963D1FDEBF003DD83D0582D89F4A68E78D1B'
        timing = '203332B400B0B6FCB53D7ADF180FFA84F683393E0A55D68C94F142AD615C8B45'
        exceptions = '0ECECC90BE04320E7A7CC2C9D87A2BEF6B051B20DAE9A4E0972C2D4CC43986C7'
        reports = @{
            'console.log' = 'BB1C92C6033EF4E7D6BFC6BE43029FEA86B493B1760A6B3F63EB0F573E129C79'
            'prj_tasks/pnr_1/place_route/run_route.log' = 'FBD02F9C7E37AA6B8CC6799AB47F99D5E824885FA6FC14E9B98941B32C0F1172'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_clock_summary.db' = '8E2B1B927FA93DCE2D507E687AEAB78A50E92CA663B0BB143796465EA509A7CB'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_pinout_report.db' = 'F061C5F7CC2FC0B9542EB5BB852028A58C80611F0EDCF8709BB0E82A3A04667D'
            'prj_tasks/pnr_1/place_route/report_db/route_opt_resource_utilization.db' = '2CFA6C960C2462BD0FB1E86078D61FBC2A21126F66189BB8B92BD18048525640'
            'prj_tasks/pnr_1/report_timing/report_db/check_timing_summary.db' = '5010133F929C648ACA9B1F203054CE8D52333ED7B75BFC4EEEB2FC3F816BAC9D'
            'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db' = '002A420353B074E3D67A3EC2D447580A6A63B2568270FA6DA33E0C714202E1CE'
        }
        sim_run = 'iq_cam0_preview_test6_sim_r1'
        sim_only_inputs = @('GTP_PLL_E3.v','hdmi_test6_tb.sv')
        sim_manifest = '3D52806D8E81E417C2B36882D9441BF077F8E93BF5E0D538FD67DFDB804FBB4C'
        sim_reports = @{
            'result.json' = 'C9497A573EE2F2BD976CC3EBF56B1AEEF8122FEA00F9F1292D711E60D12EC687'
            'compile.log' = 'F30B2A617DB5B687A7FDB12DAD467332AFFA7E8DC18EFD162CD539570742D732'
            'simulate.log' = '8EB0498648BE0010F41C47A4D05BA18DE2E17AFA887ED5C1102639D7938C4D80'
        }
    }
}[$variant]
if (!$candidate) { throw "No reviewed snapshot for $variant" }
$top = $candidate.top ?? 'preview_top'
$runs = Join-Path $PSScriptRoot '../../build_runs'
$source = Join-Path $runs $candidate.run
$run = [IO.Path]::GetFullPath((Join-Path $runs $RunName))
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
$ini = Join-Path $PdsHome 'arch/vendor/pango/logos/pgl50h/data/config/ini_data/Logos-PGL50H.ini'
$routed = "prj_tasks/pnr_1/place_route/${top}_pnr.adf"
$pins = 'prj_tasks/pnr_1/place_route/report_db/route_opt_io_report.db'
$timing = "prj_tasks/pnr_1/report_timing/$top.rtr"
$exceptions = "prj_tasks/pnr_1/report_timing/${top}_exception.rtr"
$reviewed = [ordered]@{
    'input_manifest.json' = $candidate.manifest
    'result.json' = $candidate.result
    $routed = $candidate.routed
    $pins = $candidate.pins ?? '374964EA61323F094623D96F888272872D37C4D538C297A13C1ECFC5D723E5F4'
    $timing = $candidate.timing
    $exceptions = $candidate.exceptions
}
foreach ($path in $candidate.reports.Keys) { $reviewed[$path] = $candidate.reports[$path] }
$simulation = $null
$initSimulation = $null
$unitSimulation = $null
$runtimeComparison = $Test4 -or $Test5

function Assert-Hash($Path, $Expected) {
    if ((Get-FileHash -LiteralPath $Path).Hash -ne $Expected) { throw "Hash mismatch: $Path" }
}
function Assert-ReviewedInputs {
    foreach ($path in $reviewed.Keys) { Assert-Hash (Join-Path $source $path) $reviewed[$path] }
    foreach ($evidence in $simulation, $initSimulation, $unitSimulation) {
        if (!$evidence) { continue }
        foreach ($path in $evidence.sha256.Keys) {
            Assert-Hash (Join-Path $evidence.path $path) $evidence.sha256[$path]
        }
    }
}

if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
Assert-Hash (Join-Path $source 'input_manifest.json') $reviewed['input_manifest.json']
$manifest = Get-Content -Raw -LiteralPath (Join-Path $source 'input_manifest.json') | ConvertFrom-Json
if ($manifest.project.top -ne $top) { throw "Unexpected top for $variant" }
if ($Test2 -and ($manifest.project.ram_diagnostic.pages -ne 2 -or
    $manifest.project.ram_diagnostic.write_clock -ne 'cfg_clk' -or
    $manifest.project.ram_diagnostic.read_clock -ne 'pix_clk')) { throw 'Unexpected TEST2 RAM clocks or pages' }
if ($Test6) {
    $config = $manifest.project.color_diagnostic
    if ($config.mode -ne 'A' -or $config.frame -ne '1280x720' -or $config.pattern -ne 'RGB888' -or
        $config.camera -ne $false -or $config.ram -ne $false -or $config.ddr -ne $false -or
        $null -ne $manifest.project.camera_id -or $manifest.constraint_mode -ne 'Audit' -or
        $manifest.timing_max_paths -ne 3000 -or
        $manifest.fdc_sha256 -ne '440CCBD6930D9FA40FCAFFC6243C44646C3958C71D5B336DC87B4A562048FDC5') {
        throw 'Unexpected TEST6 HDMI-only configuration'
    }
}
if ($Test3 -or $runtimeComparison) {
    $config = $manifest.project.preview
    if ($manifest.project.camera_id -ne 0 -or $config.variant -ne 'B' -or
        $config.office_wb -ne $false -or $config.limit_gain -ne $false -or
        $config.sensor_color_bar -ne $Test3.IsPresent -or ($runtimeComparison -and $config.runtime_color_bar -ne $true) -or
        ($Test5 -and $config.page_check -ne $true) -or
        $config.frame -ne '1280x720' -or $config.sample -ne '320x180' -or $config.ddr -ne $false -or
        $config.warm_start_assumption -ne $true -or $config.io_capture_requested -ne $false -or
        $config.cdc_trial_requested -ne $true -or $manifest.constraint_mode -ne 'Audit' -or
        $manifest.timing_max_paths -ne 3000) { throw "Unexpected $variant preview configuration" }
}
foreach ($entry in $manifest.project.inputs) { $reviewed[$entry.path] = $entry.sha256 }
$reviewed[$manifest.fdc] = $manifest.fdc_sha256
$reviewed['inputs.tcl'] = $manifest.inputs_tcl_sha256
$reviewed['run_official.tcl'] = $manifest.tcl_sha256
if ($candidate.sim_manifest) {
    $sim = Join-Path $runs ($candidate.sim_run ?? "iq_cam0_preview_${grade}_cdc_top_sim_r1")
    $simulation = [ordered]@{ path = (Resolve-Path -LiteralPath $sim).Path; sha256 = [ordered]@{} }
    $simulation.sha256['input_manifest.json'] = $candidate.sim_manifest
    foreach ($name in 'result.json', 'compile.log', 'simulate.log') {
        if (($Test3 -or $runtimeComparison -or $Test6) -and !$candidate.sim_reports[$name]) {
            throw "Missing reviewed $variant simulation evidence: $name"
        }
        $simulation.sha256[$name] = if ($candidate.sim_reports) {
            $candidate.sim_reports[$name]
        } else {
            (Get-FileHash -LiteralPath (Join-Path $sim $name)).Hash
        }
    }
    $simResult = Get-Content -Raw -LiteralPath (Join-Path $sim 'result.json') | ConvertFrom-Json
    if ($simResult.from_run -ne $candidate.run -or $simResult.passed -ne $true) {
        throw "Top-level simulation has not passed for $($candidate.run)"
    }
    if ($candidate.sim_only_inputs) {
        Assert-Hash (Join-Path $sim 'input_manifest.json') $candidate.sim_manifest
        $simManifest = Get-Content -Raw -LiteralPath (Join-Path $sim 'input_manifest.json') | ConvertFrom-Json
        if ($simManifest.from_run -ne $candidate.run) { throw "$variant simulation source mismatch" }
        if ($Test3 -and '+define+PREVIEW_SENSOR_COLOR_BAR' -notin $simManifest.options) {
            throw 'TEST3 top-level simulation did not enable the sensor test mode'
        }
        if ($runtimeComparison -and ('preview_mode_tb.sv' -notin $simManifest.inputs.path -or
                                    'preview_mode_switch.v' -notin $simManifest.inputs.path)) {
            throw "$variant runtime mode simulation inputs missing"
        }
        if ($Test5 -and ('+define+PREVIEW_PAGE_CHECK' -notin $simManifest.options -or
            'preview_page_check.v' -notin $simManifest.inputs.path -or
            'preview_check_panel.v' -notin $simManifest.inputs.path)) {
            throw 'TEST5 frame check simulation inputs missing'
        }
        foreach ($entry in $simManifest.inputs) {
            if ($entry.path -notin $candidate.sim_only_inputs -and
                $reviewed[$entry.path] -ne $entry.sha256) { throw "$variant simulation mismatch: $($entry.path)" }
            $simulation.sha256[(Split-Path $entry.path -Leaf)] = $entry.sha256
        }
    }
}
if ($Test5) {
    $unit = Join-Path $runs $candidate.unit_run
    $unitSimulation = [ordered]@{ path = (Resolve-Path -LiteralPath $unit).Path; sha256 = [ordered]@{} }
    foreach ($name in 'input_manifest.json', 'result.json', 'compile.log', 'simulate.log') {
        if (!$candidate.unit_reports[$name]) { throw "Missing reviewed TEST5 unit evidence: $name" }
        $unitSimulation.sha256[$name] = $candidate.unit_reports[$name]
        Assert-Hash (Join-Path $unit $name) $unitSimulation.sha256[$name]
    }
    $unitResult = Get-Content -Raw -LiteralPath (Join-Path $unit 'result.json') | ConvertFrom-Json
    $unitManifest = Get-Content -Raw -LiteralPath (Join-Path $unit 'input_manifest.json') | ConvertFrom-Json
    if ($unitResult.from_run -ne $candidate.run -or $unitResult.passed -ne $true -or
        $unitManifest.from_run -ne $candidate.run -or 'preview_page_check_tb.sv' -notin $unitManifest.inputs.path) {
        throw 'TEST5 checker simulation has not passed for the routed snapshot'
    }
    foreach ($name in 'preview_page_check.v', 'ipml_sdpram_v1_13_event_fifo.v') {
        $entry = $unitManifest.inputs | Where-Object path -eq $name
        if (!$entry -or $entry.sha256 -ne $reviewed[$name]) { throw "TEST5 unit RTL mismatch: $name" }
    }
    foreach ($entry in $unitManifest.inputs) { $unitSimulation.sha256[$entry.path] = $entry.sha256 }
}
if ($Test3) {
    $init = Join-Path $runs $candidate.init_run
    $initSimulation = [ordered]@{ path = (Resolve-Path -LiteralPath $init).Path; sha256 = [ordered]@{} }
    foreach ($path in $candidate.init_reports.Keys) {
        $initSimulation.sha256[$path] = $candidate.init_reports[$path]
        Assert-Hash (Join-Path $init $path) $candidate.init_reports[$path]
    }
    $initResult = Get-Content -Raw -LiteralPath (Join-Path $init 'modelsim_result.json') | ConvertFrom-Json
    if ($initResult.suite -ne 'Init' -or $initResult.passed -ne $true -or $initResult.pds_exit_code -ne 0) {
        throw 'TEST3 initializer simulation has not passed'
    }
    $initLog = Get-Content -Raw -LiteralPath (Join-Path $init 'sim/behav/run_behav_simulate.log')
    foreach ($marker in 'PASS camera_color_bar fault=0 writes=258 reads=44',
                        'PASS camera_color_bar fault=24 writes=258 reads=43', 'PASS camera_init_tb') {
        if (!$initLog.Contains($marker)) { throw "Missing TEST3 initializer case: $marker" }
    }
    $initInputs = Get-Content -Raw -LiteralPath (Join-Path $init 'input_manifest.json') | ConvertFrom-Json
    foreach ($name in 'camera_ov5640_profile.v', 'camera_ov5640_init.v', 'camera_sccb_master.v') {
        $path = "rtl/capture/$name"
        $entry = $initInputs.inputs | Where-Object path -eq $path
        if ($entry.sha256 -ne $reviewed[$name]) { throw "TEST3 initializer RTL mismatch: $name" }
        $initSimulation.sha256[$path] = $entry.sha256
    }
    $initModels = Get-Content -Raw -LiteralPath (Join-Path $init 'modelsim_manifest.json') | ConvertFrom-Json
    foreach ($name in 'camera_init_tb.v', 'ov5640_sccb_model.v', 'modelsim_compile.do', 'modelsim_run.do') {
        $path = "testbench/$name"
        $entry = $initModels.inputs | Where-Object path -eq $path
        if (!$entry.sha256) { throw "Missing TEST3 initializer simulation source: $name" }
        $initSimulation.sha256[$path] = $entry.sha256
    }
    if ($initSimulation.sha256['testbench/ov5640_sccb_model.v'] -ne $simulation.sha256['ov5640_sccb_model.v']) {
        throw 'TEST3 SCCB models do not match'
    }
}
Assert-ReviewedInputs
Assert-Hash $shell $manifest.tool_sha256
$iniHash = '67941C5EEF9D7E465E1012A5ACE835F1A49E39959EC68D98FEDF69AFCEA767CB'
Assert-Hash $ini $iniHash

$null = New-Item -ItemType Directory -Path $run
$db = Join-Path $run "${top}_pnr.adf"
$tcl = Join-Path $run 'export_d_lab.tcl'
Copy-Item -LiteralPath (Join-Path $source $routed) -Destination $db
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'export_d_lab.tcl') -Destination $tcl
Assert-Hash $db $reviewed[$routed]
$exportManifest = [ordered]@{
    preview = $variant
    source = (Resolve-Path -LiteralPath $source).Path
    source_sha256 = $reviewed
    simulation = $simulation
    pds_shell_sha256 = $manifest.tool_sha256
    device_ini_sha256 = $iniHash
    export_ps1_sha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash
    export_tcl_sha256 = (Get-FileHash -LiteralPath $tcl).Hash
    use = 'Same-board warm JTAG lab test only, with operator approval.'
}
if ($initSimulation) { $exportManifest.initializer_simulation = $initSimulation }
if ($unitSimulation) { $exportManifest.page_checker_simulation = $unitSimulation }
$exportManifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8

$result = [ordered]@{
    artifact_checks_passed = $false; board_validation = 'NOT_RUN'; programmed_hardware = $false
}
$logPath = Join-Path $run 'console.log'
Push-Location -LiteralPath $run
try {
    & $shell -file $tcl -work_dir $run -project_name "cam0_${grade}_${kind}" 2>&1 |
        Tee-Object -FilePath $logPath | Where-Object { $_ -match '^(CAM0_PREVIEW|[EFW]:)|bitstream file' }
    $result.pds_exit_code = $LASTEXITCODE
    $log = Get-Content -Raw -LiteralPath $logPath
    if ($result.pds_exit_code -ne 0 -or $log -match '(?m)^[EF]:' -or
        $log -notmatch '(?m)^CAM0_PREVIEW_LAB_EXPORT_COMPLETE\s*$') {
        throw "Offline export did not complete: $logPath"
    }
    $bits = @(Get-ChildItem -LiteralPath $run -Recurse -File -Filter '*.sbit')
    $reports = @(Get-ChildItem -LiteralPath $run -Recurse -File -Filter 'generate_bit_stream_settings.db')
    if ($bits.Count -ne 1 -or $reports.Count -ne 1) { throw 'Expected one .sbit and one configuration report' }
    if ($bits[0].Length -ne 2101696 -or @(Get-ChildItem -LiteralPath $run -Recurse -File -Filter '*.bin').Count) {
        throw 'Unexpected programming file output'
    }
    $header = [Text.Encoding]::ASCII.GetString((Get-Content -AsByteStream -TotalCount 180 -LiteralPath $bits[0].FullName))
    if ($header -notmatch 'PANGO MICROSYSTEMS' -or $header -notmatch "\b$top\b" -or
        $header -notmatch 'Logos-PGL50H--6-FBG484' -or $header -notmatch '2025\.2.*211867') {
        throw 'Programming file header does not match the reviewed design'
    }

    [xml]$report = Get-Content -Raw -LiteralPath $reports[0].FullName
    $expected = [ordered]@{
        'Part' = @('PGL50H-6FBG484')
        'Top Module' = @($top)
        'Pre-Generate Bitstream Tcl' = @('')
        'Post-Generate Bitstream Tcl' = @('')
        'Create Bit File' = @('true','Yes')
        'Create Bin File' = @('false','No')
        'Compress Bitstream' = @('false','No')
        'Disable Cyclic Redundancy Checking(CRC)' = @('false','disable')
        'Unused IO Status' = @('PULLDOWN','PULLDW')
        'Master Configuration Clock Frequency' = @('3.125M')
        'Wake Up Clock' = @('Master Configuration Clock')
        'Wake Up Time Slot Length' = @('1')
        'Done Time Slot' = @('T1')
        'Gwen Time Slot' = @('T3')
        'Grsn Time Slot' = @('T4')
        'Gouten Time Slot' = @('T2')
        'Select Persist Pin' = @('None')
        'Encrypt Bitstream' = @('false','No')
    }
    $settings = [ordered]@{}
    foreach ($row in $report.SelectNodes('//row[count(data)=2]')) {
        $cells = $row.SelectNodes('data')
        $key = $cells[0].InnerText
        if ($expected.Contains($key)) {
            if ($settings.Contains($key)) { throw "Duplicate option in configuration report: $key" }
            $settings[$key] = $cells[1].InnerText
        }
    }
    $result.settings = $settings
    $result.settings_report = $reports[0].FullName
    $result.settings_report_sha256 = (Get-FileHash -LiteralPath $reports[0].FullName).Hash
    foreach ($key in $expected.Keys) {
        if ($settings[$key] -notin $expected[$key]) {
            throw "Unreviewed effective configuration setting: $key = $($settings[$key])"
        }
    }
    Assert-Hash $db $reviewed[$routed]
    Assert-ReviewedInputs
    Assert-Hash $ini $iniHash

    $filename = if ($candidate.diagnostic_tag) {
        "FPGA_v1_CAM0_$($candidate.diagnostic_tag)_LAB_$($RunName.Split('_')[-1].ToUpperInvariant()).sbit"
    } elseif ($grade -eq 'd') {
        "FPGA_v1_CAM0_PREVIEW_D_LAB_$($RunName.Split('_')[-1].ToUpperInvariant()).sbit"
    } else {
        "FPGA_v1_CAM0_PREVIEW_$($Preview.ToUpperInvariant())_TEST.sbit"
    }
    $artifact = Join-Path $run $filename
    Copy-Item -LiteralPath $bits[0].FullName -Destination $artifact
    Assert-Hash $artifact (Get-FileHash -LiteralPath $bits[0].FullName).Hash
    $result.bitstream_path = $artifact
    $result.bitstream_bytes = (Get-Item -LiteralPath $artifact).Length
    $result.bitstream_sha256 = (Get-FileHash -LiteralPath $artifact).Hash
    $result.artifact_checks_passed = $true
    Write-Output $artifact
} catch {
    $result.failure = $_.Exception.Message
    throw
} finally {
    Pop-Location
    $result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
