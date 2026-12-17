export const zh = {
  title: 'Claude 环境与网络健康体检',
  subtitle: '仅本地只读检测 · 不读写凭证与历史记录',
  scoreLabel: '健康评分',
  grades: {
    low_risk: '低风险（环境健康）',
    medium_risk: '中风险（建议排查）',
    high_risk: '高风险（存在封号雷区）',
  },
  statusBadge: {
    pass: '正常',
    warn: '注意',
    fail: '高危',
    info: '提示',
  },
  asnTypes: {
    residential: '住宅/消费级宽带',
    datacenter: '机房/VPS 节点',
    vpn: '商业 VPN 节点',
    unknown: '未知网络归属',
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
    dns: 'DNS 与链路可达',
    env: '本地环境一致性',
    activePath: '当前主出口',
    directPath: '裸连对比',
    proxyMode: '代理状态',
    tunActive: 'TUN 透明代理接管',
    offlineTag: '离线仅本地检查',
    none: '未开启',
    on: '已开启',
    off: '未设置',
    unreachable: '不可达（无泄露）',
    reachable: '可达',
    fakeIpTag: 'Clash/Mihomo Fake-IP（正常代理接管）',
  },
  sections: {
    checks: '分项体检结果',
    findings: '风险与建议',
    mythNote: '客观说明',
  },
  antiMythSummary:
    '本地系统时区/语言与出口不一致属正常现象，无需修改电脑时间，也无需所谓“养号 2-3 天”。核心在于避免不受支持地区直连、代理分流漏流量与 IPv6 裸连。',
  footer:
    '全程只读 · 默认遮罩IP · --en 英文 | --show-ip 完整IP | --json',
  findings: {
    egress_probe_failed: {
      title: '无法探测当前出口 IP',
      detail: '所有公网 IP 查询源均超时或失败，请检查代理端口是否存活或放宽 --timeout。',
      fix: 'node bin/claude-env-check.mjs --timeout 8000',
    },
    egress_unsupported_region: {
      title: '出口地区不在 Anthropic 支持列表内',
      detail: (m) => `当前主出口地区为 ${m.countryCode || '未知'}，直接访问会触发风控拦截或封号。`,
      fix: '请将代理切换至 US / JP / SG / GB 等受支持地区节点。',
    },
    egress_unknown_region: {
      title: '出口地区未能明确识别',
      detail: (m) => `探测到的地区代码为 ${m.countryCode || '未知'}，请核实节点实际落地位置。`,
      fix: null,
    },
    egress_datacenter_asn: {
      title: '当前出口为常见机房 / VPS ASN',
      detail: (m) => `归属 ${m.asn || ''} ${m.org || ''}。机房共享 IP 易被多人共用触发频繁验证或降权，建议优先选住宅宽带或干净独享线路。`,
      fix: null,
    },
    egress_vpn_asn: {
      title: '当前出口为商业 VPN 公共出口',
      detail: (m) => `归属 ${m.asn || ''} ${m.org || ''}。公共 VPN 出口并发混杂度高，更容易遇到风控校验。`,
      fix: null,
    },
    egress_unknown_asn: {
      title: '出口 ASN 暂未收录于内置规则库',
      detail: (m) =>
        m.asn || m.org
          ? `探测归属为 ${[m.asn, m.org].filter(Boolean).join(' ')}，暂无法自动判定住宅或机房性质，请结合线路来源自行确认。`
          : '当前查询源未返回 ASN 与组织信息，请结合实际线路自行确认。',
      fix: null,
    },
    ipv6_unsupported_leak: {
      title: '检测到 IPv6 裸连泄露（高危）',
      detail: (m) => `直连 IPv6 出口落在 ${m.countryCode || '不受支持地区'}，而代理仅接管了 IPv4；双栈请求可能直接暴露真实地区。`,
      fix: 'macOS 排查命令: networksetup -setv6off "Wi-Fi"  (或在代理中开启 IPv6 接管)',
    },
    ipv6_region_split: {
      title: 'IPv4 与 IPv6 出口地区不一致',
      detail: (m) => `IPv4 出口在 ${m.v4Country || '?'}，但直连 IPv6 出口在 ${m.v6Country || '?'}，双栈切换易触发会话异常。`,
      fix: '建议关闭系统 IPv6 或确保代理同时接管 IPv6 流量。',
    },
    no_proxy_bypass: {
      title: 'NO_PROXY 规则绕过了 Anthropic 域名',
      detail: (m) => `命中规则: ${(m.patterns || []).join(', ')}。这会导致 Claude Code 终端无视代理直接裸连。`,
      fix: '请从 NO_PROXY 中移除 * 或 anthropic.com / claude.ai。',
    },
    proxy_split_system_vs_terminal: {
      title: '浏览器走了代理，但终端直连（分流分裂）',
      detail: (m) => `系统代理已开启（出口 ${m.sysCountry || '?'}），但终端未设置 HTTP(S)_PROXY（直连出口 ${m.directCountry || '?'}）。Claude 网页版正常，Claude Code 会直接裸连封号。`,
      fix: 'export HTTPS_PROXY=http://127.0.0.1:<端口> HTTP_PROXY=http://127.0.0.1:<端口>',
    },
    proxy_env_missing_tun_masked: {
      title: '系统代理已开但终端环境变量为空',
      detail: '当前直连与系统代理同出口（可能开启了 TUN 模式）。若日后关闭 TUN，Claude Code 将直接裸连。',
      fix: '建议同时在 ~/.zshrc 配置 HTTPS_PROXY / ALL_PROXY，或确保 TUN 始终开启。',
    },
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
    dns_hijack: {
      title: 'Claude 域名解析异常（疑似 DNS 污染或 hosts 劫持）',
      detail: 'claude.ai 或 api.anthropic.com 被解析到了本地回环/私网地址，请检查本机 hosts 或 DNS 设置。',
      fix: '检查命令: grep -E "claude|anthropic" /etc/hosts',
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
    clash_fake_ip_detected: {
      title: '检测到 Fake-IP 解析 (198.18.0.0/15)',
      detail: '这是 Clash / Mihomo / Surge TUN 模式的正常虚 IP 接管，并非 DNS 劫持。',
      fix: null,
    },
    claude_settings_no_proxy_bypass: {
      title: '~/.claude/settings.json 中的 NO_PROXY 绕过了 Anthropic',
      detail: 'Claude Code 配置文件内的 env.NO_PROXY 会覆盖直连策略导致裸连。',
      fix: '请检查 ~/.claude/settings.json 中的 env.NO_PROXY 字段（无需改任何密钥）。',
    },
    claude_settings_proxy_conflict: {
      title: '~/.claude/settings.json 代理配置与终端不一致',
      detail: (m) => `settings.json 指定了 ${m.settingsProxy}，与当前终端代理不一致。`,
      fix: null,
    },
    claude_local_gateway: {
      title: '检测到本地代理/切换网关 (ANTHROPIC_BASE_URL)',
      detail: (m) =>
        `当前指向 ${m.baseUrl}（来自${m.source}，常见于 cc-switch 等工具），上游仍可能走官方接口，实际出口取决于该服务自身代理配置。`,
      fix: null,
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
  },
};
