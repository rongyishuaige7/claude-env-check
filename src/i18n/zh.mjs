export const zh = {
  title: 'Claude 环境与网络健康体检',
  subtitle: '只读检测 · 评分仅反映已观察到的风险',
  scoreLabel: '健康评分',
  coverage: {
    offline: '仅本地检查', offline_unscored: '仅本地检查（未测网络）',
    incomplete: '检测不完整', unscored: '未做网络检测', skipped: '未检测',
    proxy: '安全代理模式（跳过直连/IPv6/本地 DNS）；加 --full 可做完整防封体检', reference: '第三方参考',
    missing: '未核验项', web_trace: '网页出口', api_trace: 'API出口', direct: '直连对比',
    env_proxy: '终端代理', system_proxy: '系统代理', pac: 'PAC规则',
    connectivity: '站点连通性', dns: 'DNS', ipv6: 'IPv6', settings: '配置文件',
    upstream: '上游链路', settings_proxy: '配置文件中的代理', residue: '本机残留',
    hint_tun: '检测到默认 TUN 路由；默认仅走显式代理防裸连，加 --tun 经 TUN 体检或 --full 完整排查',
    hint_tun_missing: '未检测到接管默认路由的 TUN 网卡（仅 Fake-IP 路由无法防裸连）；请开启全局 TUN 或配置显式代理',
    hint_tun_probed: '已通过 TUN 检测出口与连通性；加 --full 额外排查 IPv6 与 DNS 泄露',
    hint_no_proxy: '未检测到显式代理，已跳过联网防裸连；配置代理，或加 --tun（TUN模式）/ --full 完整体检',
    hint_proxy_dns: '安全代理模式（跳过直连/IPv6/Fake-IP）；加 --full 核实国内 DNS 接管',
    hint_proxy: '安全代理模式（跳过直连/IPv6/本地 DNS）；加 --full 可做完整防封体检',
    verdict_high: '结论: 存在高危封号风险，建议先处理下方扣分项再登录主力或新账号。',
    verdict_medium: '结论: 可用但存在扣分风险，建议优先处理下方黄色注意项。',
    verdict_low: '结论: 已测项健康，可放心使用 Claude 网页版与 Claude Code。',
    cap_unverified_proxy: '默认模式跳过 IPv6/DNS 泄露核验，加 --full 核验后解锁完整评分',
    cap_unverified_proxy_upstream: '默认跳过 IPv6/DNS 且本地网关上游不可见，总分封顶 85（--full 仅补查泄露，无法核验网关上游）',
    cap_unverified_upstream: '本地网关上游链路不可见，总分封顶 85（实际出口取决于网关配置）',
    cap_unverified_generic: '部分关键项未能核验，总分上限封顶 85；请补全核验后再确认',
    hint_agent_tun: '检测到默认 TUN 路由；安全模式已跳过联网防裸连。如需检测全局 TUN，请先询问用户确认后再加 --tun，禁止直连或自行发起外部探测',
    hint_agent_no_proxy: '未检测到显式代理，已跳过联网防裸连；请引导用户配置显式代理（或确认全局 TUN 后再加 --tun），禁止直连或自行发起外部探测',
    cap_unverified_agent_proxy: '安全代理模式跳过直连/IPv6/本地 DNS，总分封顶 85（--agent 模式下禁止直连探测）',
    cap_unverified_agent_proxy_upstream: '安全代理模式跳过 IPv6/DNS 且本地网关上游不可见，总分封顶 85（--agent 模式下禁止直连探测）',
  },
  grades: {
    unscored: '未测网络',
    low_risk: '低风险（已检测项）',
    medium_risk: '中风险（建议排查）',
    high_risk: '高风险',
  },
  statusBadge: {
    pass: '正常',
    warn: '注意',
    fail: '高危',
    info: '提示',
    skip: '跳过',
  },
  asnTypes: {
    residential: '住宅宽带',
    datacenter: '机房/VPS',
    transit: '中转骨干',
    vpn: '商业 VPN',
    unknown: '未知归属',
  },
  egressSources: {
    env_proxy: '环境变量代理',
    system_proxy: '系统代理',
    tun_proxy: 'TUN 透明代理',
    direct: '直连出口',
    offline: '离线模式',
  },
  labels: {
    egress: '出口地区与归属',
    ipv6: 'IPv6 裸连泄露',
    proxy: '代理分流一致性',
    dns: '域名与链路可达',
    env: '本地环境与时钟',
    residue: '账号与设备残留',
    residueClean: '未发现旧账号或设备指纹残留',
    residueUnverified: '部分残留项无法读取（未核验）',
    residueActive: (n) => `${n} 项（在用无需处理，换号需清场）`,
    residueHeavy: (n) => `${n} 项多维宿主机残留 (-10)`,
    ipv6ProxySkipped: '安全模式跳过（加 --full 排查）',
    ipv6AgentSkipped: '安全模式跳过（禁止直连探测）',
    clockOk: 'UTC 时钟正常',
    auxOkTag: '附属域OK',
    residueTags: {
      device_id: '设备ID',
      oauth_account: '历史账号',
      telemetry: '遥测缓存',
      sessions: '历史会话',
      credentials: '系统凭据',
      desktop_storage: '桌面端存储',
    },
    activePath: '出口链路',
    directPath: '裸连对比',
    proxyMode: '代理状态',
    tunActive: 'TUN 透明代理接管',
    offlineTag: '离线仅本地检查',
    none: '未开启',
    on: '已开启',
    off: '未设置',
    unreachable: '未探测到可用出口',
    ipv6LocalOn: '网卡已启用IPv6，出口未验证',
    lookupFailed: '探测失败',
    reachable: '可达',
    dnsLeakTag: '(DNS泄露)',
    domesticDnsTag: '(国内DNS)',
    auxSplitTag: '(辅助域异常)',
    fakeIpTag: 'Fake-IP',
  },
  sections: {
    checks: '分项体检',
    findings: '风险与建议',
    actionableFindings: '扣分项与修复建议',
    advisoryFindings: '补充提示（不扣分）',
    mythNote: '客观说明',
  },
  antiMythSummary:
    '时区/语言差异不影响使用，无需改系统时间或“养号”；请用原版浏览器 + 独立 Profile（勿用反指纹浏览器），勿向第三方提交 Cookie 或 Org ID。',
  footer:
    '--full 查IPv6/DNS泄露 · --cleanup-check 换号清场 · --watch 监控 · --en',
  agentFooter:
    '--agent 安全只读 · --cleanup-check 换号清场 · --offline 离线 · --en',
  findings: {
    egress_probe_failed: {
      title: '无法探测当前出口 IP',
      detail: '所有公网 IP 查询源均超时或失败，请检查代理端口是否存活或放宽 --timeout。',
      fix: 'claude-env-check --timeout 8000',
    },
    egress_unsupported_region: {
      title: '出口地区不在 Anthropic 支持列表内',
      detail: (m) => `检测到出口地区为 ${m.countryCode || '未知'}，该地区可能受到访问限制。`,
      fix: '请将代理切换至 US / JP / SG / GB 等受支持地区节点。',
    },
    egress_unknown_region: {
      title: '出口地区未能明确识别',
      detail: (m) => `探测到的地区代码为 ${m.countryCode || '未知'}，请核实节点实际落地位置。`,
      fix: null,
    },
    egress_relay_vps_asn: {
      title: '当前出口为高危中转 / 共享机房 ASN',
      detail: (m) =>
        `${m.asn || ''} ${m.org || ''}（常见中转/共享机房，封顶 60）。建议仅作前置中转，切勿直出登录或注册 Claude。`,
      fix: null,
    },
    egress_datacenter_asn: {
      title: '当前出口为常见机房 / VPS ASN',
      detail: (m) =>
        m.subType === 'relay_vps'
          ? `${m.asn || ''} ${m.org || ''}（常见中转机房）。建议仅作前置中转，切勿直出登录或注册 Claude。`
          : `${m.asn || ''} ${m.org || ''}。共享机房 IP 易触发频繁验证，建议优先切换住宅宽带或独享线路。`,
      fix: null,
    },
    egress_transit_asn: {
      title: '当前出口属于骨干/转接网络（疑似商业托管或伪家宽）',
      detail: (m) =>
        `归属 ${m.asn || ''} ${m.org || ''}。虽然名称类似运营商，但实际常为机房上游或廉价广播住宅段，弹 KYC 概率高于原生消费者家宽。`,
      fix: null,
    },
    egress_vpn_asn: {
      title: '当前出口为商业 VPN 公共出口',
      detail: (m) =>
        `归属 ${m.asn || ''} ${m.org || ''}（商业 VPN 公共出口，封顶 60）。并发混杂度高，切勿直出登录主力或新账号。`,
      fix: null,
    },
    egress_unknown_asn: {
      title: '出口 ASN 暂未收录于内置规则库',
      detail: (m) =>
        m.asn || m.org
          ? `探测归属为 ${[m.asn, m.org].filter(Boolean).join(' ')}，暂无法自动确认是否属于住宅宽带，保守扣 5 分，请结合线路来源自查。`
          : '当前查询源未返回 ASN 与组织信息，无法确认是否属于住宅宽带（保守扣 5 分），请结合实际线路自查。',
      fix: null,
    },
    ipv6_unsupported_leak: {
      title: '检测到 IPv6 裸连泄露（高危）',
      detail: (m) => `直连 IPv6 出口落在 ${m.countryCode || '不受支持地区'}，而代理仅接管了 IPv4；双栈请求可能直接暴露真实地区。`,
      fix: (_m, platform) =>
        platform === 'win32'
          ? '请在 Windows 网卡属性中取消勾选 IPv6，或在代理客户端开启 IPv6 接管。'
          : platform === 'linux'
            ? 'sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1  (或在代理中开启 IPv6 接管)'
            : 'macOS 排查命令: networksetup -setv6off "Wi-Fi"  (或在代理中开启 IPv6 接管)',
    },
    ipv6_unknown_region: {
      title: '检测到直连 IPv6 可达但归属地区未知',
      detail: '直连 IPv6 未被代理阻断，但查询源未能确认其所属国家/地区，存在绕过代理泄露风险。',
      fix: (_m, platform) =>
        platform === 'win32'
          ? '建议在 Windows 网卡属性中禁用 IPv6，或确认代理已接管 IPv6 流量。'
          : platform === 'linux'
            ? '建议关闭系统 IPv6 或确认代理客户端已接管 IPv6 流量。'
            : 'macOS 关闭 Wi-Fi IPv6: networksetup -setv6off "Wi-Fi"',
    },
    ipv6_region_split: {
      title: 'IPv4 与 IPv6 出口地区不一致',
      detail: (m) => `IPv4 出口在 ${m.v4Country || '?'}，但直连 IPv6 出口在 ${m.v6Country || '?'}，双栈切换易触发会话异常。`,
      fix: '建议关闭系统 IPv6 或确保代理同时接管 IPv6 流量。',
    },
    ipv6_local_enabled: {
      title: '本机网卡仍存在公网 IPv6 地址（休眠/重连隐患）',
      detail: (m) =>
        m.hasCnGlobalV6
          ? '当前探测未直连，但本地网卡分配了国内运营商 IPv6 地址；代理崩溃或电脑休眠唤醒瞬间可能通过 IPv6 裸连。'
          : '当前探测未直连，但本地网卡已启用公网 IPv6；为防代理抖动瞬间泄漏，建议关闭系统网卡 IPv6。',
      fix: (_m, platform) =>
        platform === 'win32'
          ? '建议在 Windows 网络适配器属性中取消勾选 Internet 协议版本 6 (TCP/IPv6)。'
          : platform === 'linux'
            ? 'Linux 临时禁用: sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1'
            : 'macOS 关闭 Wi-Fi IPv6: networksetup -setv6off "Wi-Fi"',
    },
    no_proxy_bypass: {
      title: 'NO_PROXY 规则绕过了 Anthropic 域名',
      detail: (m) => `命中规则: ${(m.patterns || []).join(', ')}。这会导致 Claude Code 终端无视代理直接裸连。`,
      fix: '请从 NO_PROXY 中移除 * 或 anthropic.com / claude.ai。',
    },
    proxy_split_system_vs_terminal: {
      title: '浏览器走了代理，但终端直连（分流分裂）',
      detail: (m) => `系统代理已开启（出口 ${m.sysCountry || '?'}），但终端未设置 HTTP(S)_PROXY（直连出口 ${m.directCountry || '?'}）。Claude 网页版正常，终端连接存在直连风险。`,
      fix: (m, platform) => {
        const u = m?.sysUrl || 'http://127.0.0.1:<端口>';
        return platform === 'win32'
          ? `$env:HTTPS_PROXY="${u}"; $env:HTTP_PROXY="${u}"`
          : `export HTTPS_PROXY=${u} HTTP_PROXY=${u}`;
      },
    },
    proxy_env_missing_tun_masked: {
      title: '系统代理已开但终端环境变量为空',
      detail: (m) =>
        m.tunActive
          ? '当前已检测到 TUN 接管且直连与系统代理同出口，但若日后关闭 TUN，Claude Code 将直接裸连。'
          : '当前直连与系统代理同出口（可能开启了 TUN 模式）或离线未核对。若日后关闭 TUN，Claude Code 将直接裸连。',
      fix: '建议同时在 shell 配置 HTTPS_PROXY / ALL_PROXY，或确保 TUN 始终开启。',
    },
    proxy_env_unreachable: { title: '终端代理探测失败', detail: '请检查终端代理地址和连接状态。' },
    proxy_system_unreachable: { title: '系统代理探测失败', detail: '请检查系统代理地址和连接状态。' },
    proxy_system_env_mismatch: {
      title: '系统代理与终端代理出口地区不一致',
      detail: (m) => `系统代理出口为 ${m.sysCountry || '?'}，终端环境变量出口为 ${m.envCountry || '?'}，网页与 Claude Code 同号双地登录易触发风控。`,
      fix: '请统一浏览器系统代理与终端环境变量指向同一本地代理端口。',
    },
    proxy_env_only_browser_risk: {
      title: '仅终端设置了代理，系统代理未开启',
      detail: (m) => `裸连出口为 ${m.directCountry || '?'}（非支持区）。若未开启 TUN 或浏览器插件代理，网页端与桌面端会裸连。`,
      fix: '使用网页端或桌面端前，请确认系统代理或 TUN 模式已开启。',
    },
    tun_not_active: {
      title: '未检测到系统级 TUN 虚拟网卡接管',
      detail: '当前依赖系统代理/环境变量，Claude Desktop 后台、UDP/QUIC 及浏览器 WebRTC 仍可能绕过代理；请核实浏览器与终端出口完全一致并封堵 WebRTC。',
      fix: '建议在代理客户端开启 TUN（增强模式），或运行 --watch 查看连接状态。',
    },
    proxy_missing_localhost_bypass: {
      title: '代理直连白名单缺少 localhost / 127.0.0.1',
      detail: (m) =>
        `来源 (${(m.sources || []).join(', ')}) 缺少 ${(m.missingItems || ['localhost', '127.0.0.1']).join(' / ')}。Claude Code OAuth 浏览器回调与本地切换网关可能被代理劫持卡死。`,
      fix: '在系统代理忽略列表与 NO_PROXY 中补上 localhost,127.0.0.1,::1',
    },
    proxy_env_var_conflict: {
      title: '终端代理环境变量存在多值或大小写冲突',
      detail: (m) => `检测到配置冲突: ${(m.conflicts || []).join('、')}，不同 CLI 程序可能分别走了不同端口。`,
      fix: (_m, platform) =>
        platform === 'win32'
          ? '执行 Get-ChildItem Env:*proxy* 核对并统一端口配置。'
          : '执行 env | grep -i proxy 核对并统一大小写及端口配置。',
    },
    proxy_pac_ignored_by_cli: {
      title: '系统为 PAC 代理（终端 CLI 忽略）',
      detail: '系统开启了 PAC 自动代理，但终端未设 HTTPS_PROXY 且未启用 TUN。PAC 仅对浏览器生效，Node.js 与 Claude Code 会直接忽略 PAC 导致裸连。',
      fix: (_m, platform) =>
        platform === 'win32'
          ? '请开启代理客户端 TUN 模式，或在终端显式设置 $env:HTTPS_PROXY="http://127.0.0.1:<端口>"。'
          : '请开启代理客户端 TUN（增强模式），或在终端显式 export HTTPS_PROXY=http://127.0.0.1:<端口>。',
    },
    dns_hijack: {
      title: 'Claude 域名解析异常（疑似 DNS 污染或 hosts 劫持）',
      detail: 'claude.ai 或 api.anthropic.com 被解析到了本地回环/私网地址，请检查本机 hosts 或 DNS 设置。',
      fix: (_m, platform) =>
        platform === 'win32'
          ? '检查 hosts 文件: C:\\Windows\\System32\\drivers\\etc\\hosts'
          : '检查命令: grep -E "claude|anthropic" /etc/hosts',
    },
    tls_verification_failed: {
      title: 'HTTPS 证书校验失败',
      detail: '连接 Anthropic 时 TLS 证书不可信，可能存在中间人拦截、代理证书问题或链路劫持。',
      fix: null,
    },
    endpoint_unreachable: {
      title: 'Anthropic 核心域名不可达',
      detail: (m) => `无法建立安全连接: ${(m.hosts || []).join(', ')}（可能超时、被重置或返回 451）。`,
      fix: '请确认当前代理节点可正常访问 https://claude.ai 与 https://api.anthropic.com。',
    },
    endpoint_high_latency: {
      title: 'Anthropic 接口往返延迟偏高',
      detail: (m) => `探测最高往返耗时 ${m.maxRttMs} ms，日常对话或 Claude Code 流式输出可能卡顿。`,
      fix: null,
    },
    anthropic_aux_domain_issue: {
      title: 'Anthropic 辅助域名分流异常或不可达',
      detail: (m) => {
        const list = (m.hosts || m.auxIssues || []).join(', ');
        return `主域名可达，但关联域名异常或未命中 Fake-IP：${list}。可能影响附件加载、Console 或触发直连泄露。`;
      },
      fix: '请将 claude.ai、claude.com、anthropic.com、claudeusercontent.com 统一走代理。',
    },
    stripe_checkout_route_split: {
      title: '支付域名 checkout.stripe.com 未命中 Fake-IP',
      detail: 'claude.ai 走 Fake-IP 代理，但 checkout.stripe.com 解析为真实公网 IP。日常聊天不受影响，但绑卡升级 Pro/Max 时易因支付 IP 跨区触发 Stripe 拒付。',
      fix: '如需绑卡订阅，建议将 DOMAIN-SUFFIX,stripe.com 与 stripe.network 纳入同一节点策略组。',
    },
    dns_leak_unsupported: {
      title: '检测到 DNS 解析出口泄露至非支持地区',
      detail: (m) =>
        `递归 DNS 出口落在 ${m.countryCode || 'CN/HK'}${m.org ? ` (${m.org})` : ''}，访问 IP 与 DNS 来源跨区易暴露真实位置。`,
      fix: '请在代理工具中开启 Fake-IP / 远端 DNS 解析，避免由国内运营商直接解析海外域名。',
    },
    dns_domestic_resolver: {
      title: '系统仍在使用国内 DNS 且未检测到 Fake-IP 接管',
      detail: (m) =>
        `本地系统 DNS 含 ${(m.domesticServers || []).join(', ') || '国内运营商 DNS'}，在非 Fake-IP 模式下可能导致海外域名从国内直出解析。`,
      fix: '建议开启代理客户端 DNS 劫持/Fake-IP，或配置加密海外 DNS。',
    },
    dns_leak_under_fakeip: {
      title: '检测到Fake-IP和国内系统DNS',
      detail: '核心域名均命中 Fake-IP，无法据此确认上游解析路径；若浏览器开启了内置「安全 DNS (DoH)」，可能绕过 Fake-IP 接管，建议关闭浏览器 DoH。',
      fix: null,
    },
    tls_reject_unauthorized_disabled: {
      title: '检测到 NODE_TLS_REJECT_UNAUTHORIZED=0（证书校验被关闭）',
      detail: '该环境变量会让 Node/Claude Code 跳过 HTTPS 证书验证，极易导致 TLS 异常或中间人风险。',
      fix: '请从 shell 配置与 ~/.claude/settings.json 中移除 NODE_TLS_REJECT_UNAUTHORIZED=0。',
    },
    system_clock_skew: {
      title: '系统 UTC 时钟与服务端偏差过大',
      detail: (m) => {
        const sec = Math.abs(m.clockSkewSec || 0);
        const dir = (m.clockSkewSec || 0) >= 0 ? '偏快' : '偏慢';
        return `本机 UTC 时间与 Cloudflare 服务端相差约 ${sec} 秒（${dir}）。时区不同无害，但系统绝对时间不准会导致 Cloudflare 验证码死循环或 OAuth 令牌失效。`;
      },
      fix: (_m, platform) =>
        platform === 'win32'
          ? '请在 Windows「设置 -> 时间和语言 -> 日期和时间」开启自动设置时间并点击立即同步。'
          : '请开启系统自动 NTP 时间同步（macOS: 系统设置 -> 通用 -> 日期与时间 -> 自动设定时间）。',
    },
    claude_auth_env_conflict: {
      title: '同时配置了 ANTHROPIC_API_KEY 与 ANTHROPIC_AUTH_TOKEN',
      detail: '两项认证变量同时存在且非空，常引发 Claude Code 登录态或计费路由冲突。',
      fix: '请仅保留当前使用模式所需的认证方式，清理多余环境变量。',
    },
    claude_cloud_provider_override: {
      title: '检测到第三方云托管模式变量',
      detail: (m) => `已启用 ${(m.keys || []).join(', ')}，请求将路由至云厂商托管端点而非 claude.ai 个人订阅。`,
      fix: null,
    },
    claude_settings_parse_error: {
      title: 'Claude Code 配置文件存在 JSON 语法错误',
      detail: (m) => `无法解析 ${(m.files || ['~/.claude/settings.json']).join(', ')}，其中配置的代理或网关规则可能已静默失效。`,
      fix: '请检查该 JSON 文件是否有尾随逗号、注释或语法错误。',
    },
    claude_settings_no_proxy_bypass: {
      title: 'Claude Code 配置中的 NO_PROXY 绕过了 Anthropic',
      detail: (m) => `${m.source || '~/.claude/settings.json'} 内的 env.NO_PROXY 会覆盖直连策略导致裸连。`,
      fix: (m) => `请检查 ${m.source || '~/.claude/settings.json'} 中的 env.NO_PROXY 字段（无需改任何密钥）。`,
    },
    claude_settings_proxy_conflict: {
      title: 'Claude Code 代理配置与终端不一致',
      detail: (m) => `${m.source || '~/.claude/settings.json'} 指定了 ${m.settingsProxy}，与当前终端代理不一致。`,
      fix: null,
    },
    claude_local_gateway: {
      title: '检测到本地代理/切换网关 (ANTHROPIC_BASE_URL)',
      detail: (m) => {
        const compact = String(m.baseUrl || '').replace(/^http:\/\//i, '');
        const state = m.reachable === true ? '，监听正常' : '';
        return `${compact}（来自 ${m.source}${state}），实际出口取决于该网关自身上游代理配置。`;
      },
      fix: null,
    },
    claude_local_gateway_unreachable: {
      title: '本地网关端口未监听 (ANTHROPIC_BASE_URL)',
      detail: (m) =>
        `当前指向 ${m.baseUrl}（来自 ${m.source}），但本地回环端口无服务监听，Claude Code 请求将直接失败。`,
      fix: '请先启动 cc-switch / 本地代理网关，或移除无效的 ANTHROPIC_BASE_URL 配置。',
    },
    anthropic_web_api_region_split: {
      title: 'claude.ai 与 api.anthropic.com 出口地区分裂',
      detail: (m) =>
        `网页端出口在 ${m.webCountry || '?'}，但 API 接口出口在 ${m.apiCountry || '?'}；常见于分流规则只配了 claude.ai 而漏了 api.anthropic.com。`,
      fix: '请将 DOMAIN-SUFFIX,anthropic.com 与 DOMAIN-SUFFIX,claude.ai 统一指向同一地区策略组。',
    },
    anthropic_web_api_ip_split: {
      title: 'claude.ai 与 api.anthropic.com 出口 IP 不一致',
      detail: '网页端与 API 接口虽然同国但落在了不同出口 IP，建议检查分流策略是否指向同一节点。',
      fix: null,
    },
    claude_custom_base_url: {
      title: '检测到远程自定义 API 网关 (ANTHROPIC_BASE_URL)',
      detail: (m) =>
        `当前指向 ${m.baseUrl}（来自 ${m.source}），Claude Code 请求将经由该远端中转，本机出口检测对远端上游不直接生效。`,
      fix: null,
    },
    timezone_mismatch_harmless: {
      title: '本地时区与出口地区不同（无需处理）',
      detail: (m) => `本机时区 ${m.localTimezone}，出口 ${m.egressCountry}。这不会导致封号，不需要修改系统时间或“养号”。`,
      fix: null,
    },
    local_account_residue_heavy: {
      title: '未隔离宿主机存在多维账号与设备残留',
      detail: (m) => {
        const tagMap = {
          device_id: '设备ID',
          oauth_account: '历史账号',
          telemetry: '遥测/Statsig',
          sessions: '历史会话',
          credentials: '系统凭据',
          desktop_storage: '桌面端存储',
        };
        const list = (m.summaryTags || []).map((k) => tagMap[k] || k);
        const top = list.slice(0, 4).join('、') + (list.length > 4 ? '等' : '');
        const extra = top ? `（含${top}）` : '';
        return `命中 ${m.highRiskCount || 5} 项${extra}。当前老号续用无需恐慌，但未隔离宿主机若换号或注册新号极易关联封号，建议隔离或先清场：`;
      },
      fix: 'npx -y claude-env-check --cleanup-check',
    },
    local_account_residue: {
      title: '检测到本机历史账号与设备指纹痕迹',
      detail: (m) => {
        const tagMap = {
          device_id: '设备ID',
          oauth_account: '历史账号',
          telemetry: '遥测/Statsig',
          sessions: '历史会话',
          credentials: '系统凭据',
          desktop_storage: '桌面端存储',
        };
        const list = (m.summaryTags || []).map((k) => tagMap[k] || k);
        const top = list.slice(0, 4).join('、') + (list.length > 4 ? '等' : '');
        const extra = top ? `（含${top}）` : '';
        return `命中 ${m.highRiskCount || 1} 项${extra}。当前在用无需处理，换号或封号后请先清场：`;
      },
      fix: 'npx -y claude-env-check --cleanup-check',
    },
  },
  watch: {
    banner: '实时连接与出口监测 · 按 Ctrl+C 结束',
    proxyHint: (src) => `当前监控模式: ${src}`,
    ok: '出口稳定',
    drift: '出口漂移',
    driftIp: '同区换 IP（漂移）',
    jump: (from, to) => `跨区跳变 (${from || '?'}→${to || '?'}) · 疑似自动测速切换`,
    wakeBurst: (sec) => `检测到系统休眠唤醒（间隔 ${sec}s），立即高频复检出口`,
    leak: '出口位于不支持的地区',
    proxy_down: '无可用代理',
    timeout: '请求超时',
    http_error: '站点响应异常',
    unknown: '无法确认出口',
    summary: (s) => {
      const jumpPart = s.countryDrifts ? `（跨区 ${s.countryDrifts}）` : '';
      const wakePart = s.wakeEvents ? ` | 唤醒 ${s.wakeEvents}` : '';
      return `监测结束 · 共 ${s.ticks} 次 | 漂移 ${s.drifts}${jumpPart} | 不支持地区 ${s.leaks} | 异常 ${s.errors}${wakePart}`;
    },
  },
  cleanup: {
    title: 'Claude 换号前本地残留只读审计',
    subtitle: '100% 只读 · 仅查路径与变量名，绝不读密钥值或删文件',
    statusClean: '本地 Claude Code / Desktop 相关路径与进程均已清空',
    statusResidue: (n) => `发现 ${n} 项本地残留或运行中进程（换新号前建议先清场）`,
    sections: {
      liveAndKeys: '运行中进程与持久追踪主键',
      processes: '运行中 Claude 进程',
      trackingKeys: '~/.claude.json 持久追踪主键（登出不清空，仅显示键名）',
      telemetry: '遥测、会话、备份与明文凭据',
      credentials: '系统钥匙串凭据与桌面端存储',
      paths: '本地配置与缓存路径',
      backup: '清理前建议先备份',
      envVars: '环境变量与持久化配置（仅键名，不读值）',
      shellProfileVars: 'Shell 启动脚本 / 注册表持久化变量名（仅文件名与键名，不读值）',
      browserAdvisory: '浏览器环境参考提示（仅检查目录名，不读取 Cookie/历史）',
      commands: '安全清场参考命令（仅展示，本工具绝不自动删文件）',
      manual: '必须手动核对的高风险痕迹（本工具不触碰）',
    },
    allTelemetryClean: (n) => `全部 ${n} 项遥测/会话/备份路径均已清空`,
    restTelemetryClean: (n) => `其余 ${n} 项遥测/会话/备份路径均已清空`,
    allPathsClean: (n) => `全部 ${n} 项本地配置/缓存路径均已清空`,
    restPathsClean: (n) => `其余 ${n} 项本地配置/缓存路径均已清空`,
    restCredsClean: (n) => `其余 ${n} 项系统凭据均已清空`,
    backupInline: (items) => `建议先备份: ${items.join(', ')}`,
    singleProfileHint: (browsers) =>
      `检测到 ${browsers.join(' / ')} 当前仅使用 Default 单配置文件；建议为每个 Claude 账号新建独立 Profile，并关闭浏览器内置「安全 DNS (DoH)」。`,
    antiDetectHint: (apps) =>
      `检测到本机装有反指纹浏览器（${apps.join(' / ')}）；实测反指纹浏览器更易破坏 TLS/Cookie 一致性触发风控，建议改用原版浏览器 + 独立 Profile。`,
    noTrackingKeys: '未在 ~/.claude.json 检测到持久追踪主键（userID/oauthAccount 等）',
    foundTrackingKeys: (keys) => `命中 ${keys.length} 个持久追踪字段: ${keys.join(', ')}`,
    noOsCreds: '未检测到系统级 Claude 钥匙串/凭据条目',
    noDesktopStorage: '未检测到 Claude Desktop 本地存储库（Cookies / Local Storage 等）',
    desktopStorageHit: (names) => `桌面端存储库存在: ${names.join(', ')}`,
    refCommandsDarwin: [
      '清遥测/会话/备份: rm -rf ~/.claude/telemetry ~/.claude/statsig ~/.claude/projects ~/.claude/backups ~/.claude/session-env ~/.claude/history.jsonl ~/.claude/stats-cache.json ~/.claude/.credentials.json ~/.claude.json.backup',
      '清钥匙串凭据: security delete-generic-password -s "Claude Code-credentials"; security delete-generic-password -s "Claude Safe Storage"',
      '清桌面残留: rm -rf ~/Library/Application\\ Support/Claude ~/Library/Caches/com.anthropic.claudefordesktop* ~/Library/HTTPStorages/com.anthropic.claudefordesktop* ~/Library/WebKit/com.anthropic.claudefordesktop* ~/Library/Logs/Claude',
      '重置追踪主键: 备份后移走 ~/.claude.json（或删除其中的 userID/anonymousId/machineID/oauthAccount 字段）',
    ],
    refCommandsLinux: [
      '清遥测/会话/备份: rm -rf ~/.claude/telemetry ~/.claude/statsig ~/.claude/projects ~/.claude/backups ~/.claude/session-env ~/.claude/history.jsonl ~/.claude/stats-cache.json ~/.claude/.credentials.json ~/.claude.json.backup',
      '重置追踪主键: 备份后移走 ~/.claude.json（或删除其中的 userID/anonymousId/machineID/oauthAccount 字段）',
    ],
    refCommandsWin: [
      '清遥测/会话/备份: Remove-Item "$env:USERPROFILE\\.claude\\telemetry","$env:USERPROFILE\\.claude\\statsig","$env:USERPROFILE\\.claude\\projects","$env:USERPROFILE\\.claude\\backups","$env:USERPROFILE\\.claude\\session-env","$env:USERPROFILE\\.claude\\history.jsonl","$env:USERPROFILE\\.claude.json.backup" -Recurse -Force -ErrorAction SilentlyContinue',
      '重置追踪主键: 备份后移走 $env:USERPROFILE\\.claude.json 并在 Windows 凭据管理器删除 claude/anthropic 条目',
    ],
    noProcess: '未检测到运行中的 Claude Desktop / Claude Code 进程',
    foundProcess: (n) => `发现 ${n} 个相关进程，请先完全退出`,
    existsTag: '存在',
    emptyTag: '空目录',
    cleanTag: '已清',
    noEnvVars: '未检测到残留 ANTHROPIC_* / CLAUDE_* 变量',
    manualSteps: [
      '系统凭据：macOS「钥匙串访问」或 Windows「凭据管理器」搜 claude / anthropic 删除旧条目。',
      '浏览器隔离：新建独立 Profile（勿只点退登），避免使用反指纹浏览器。',
      '彻底清站：若沿用原浏览器，清除 claude.ai、anthropic.com、stripe.com（含 Stripe Link）站点数据。',
      '出口更换：若旧号在该 IP 被封（尤其机房 IP），务必同时更换干净住宅出口，否则清机无效。',
    ],
    footer: '100% 只读检查 · 如需英文请加 --en · 输出 JSON 请加 --json',
  },
};
