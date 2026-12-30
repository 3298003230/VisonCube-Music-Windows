@{
    # 留空使用发布工具的上级目录。相对路径以实际加载的配置文件为准。
    MusicRoot = ''
    WorkRoot = ''
    ArtifactRoot = ''
    BackupRoot = ''
    # Node.js 22 的 node.exe 所在目录。也可使用 NODE_HOME 或 PATH。
    NodeHome = ''
    NpmCache = ''
    Network = @{
        # 留空沿用当前环境。示例 http://127.0.0.1:7890。
        ProxyUrl = ''
    }
    Windows = @{
        NodeModules = ''
        ElectronBuilderCache = ''
    }
    Android = @{
        NodeModules = ''
        # 留空读取 JAVA_HOME 和 ANDROID_HOME（也支持 ANDROID_SDK_ROOT）。
        JavaHome = ''
        SdkRoot = ''
        GradleHome = ''
        # 填含原签名 keystore.properties 的目录，或设置 VISONCUBE_MUSIC_SIGNING_DIR。
        SigningDirectory = ''
    }
    Cos = @{
        Command = 'coscli'
        ConfigPath = ''
        BucketAlias = ''
        Prefix = 'VisonCube/Music'
        PublicBaseUrl = 'https://download.visoncube.cn'
    }
    Git = @{
        Command = 'git'
        GitHubCommand = 'gh'
        Windows = @{
            Repository = '3298003230/VisonCube-Music-Windows'
            Checkout = ''
            BaseBranch = 'main'
        }
        Android = @{
            Repository = '3298003230/VisonCube-Music-Android'
            Checkout = ''
            BaseBranch = 'main'
        }
    }
    Server = @{
        SshCommand = 'ssh'
        Target = 'linux.visoncube.cn'
        SshConfig = ''
        CatalogPath = '/home/ubuntu/ServerCode/VisonCube/Web/update/releases.json'
        # 对象直接以 music-windows / music-android 为键时留空。
        CatalogEntriesKey = ''
        ApiBaseUrl = 'https://linux.visoncube.cn'
        WebsiteApiBaseUrl = 'https://visoncube.cn'
    }
    Sources = @{
        # 只读查看需要清单路径与数组位置。配置 FileField 后也会显示对应脚本的文件名。
        # 编辑订阅源还需要脚本目录与后端用于读取脚本的实际字段。
        ManifestPath = '/home/ubuntu/ServerCode/VisonCube/Music/sources/music_sources.json'
        ContentRoot = '/home/ubuntu/ServerCode/VisonCube/Music/sources'
        BackupRoot = '/home/ubuntu/ServerCode/VisonCube/备份/Music/发布工具'
        ManifestEndpoint = '/api/music-sources'
        EntriesKey = 'sources'
        # 自动识别 sources 数组和按账号分配的 sources 对象。
        # 账号对象格式使用 file 字段，ContentRoot 填清单所在目录。
        FileField = 'file'
        # 数组格式添加时填现有服务读取脚本的 URL 模板。支持 {source_id} {revision} {file}。
        # 按账号分配的对象格式由后端生成 content_url，此处留空。
        # 只更新既有源并沿用原脚本 URL 时可留空。
        ContentUrlTemplate = ''
        # 此开关只控制旧 sources 数组格式的五源兼容检查；账号对象清单支持可变数量。
        AllowVariableCount = $false
        VerifyTokenEnvironment = 'VISONCUBE_MUSIC_SOURCE_VERIFY_TOKEN'
    }
}
