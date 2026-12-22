// Clash Verge Rev extension for Claude-Guard 2.1.0-rc.1.
// Enter exact node names in your local copy only. If no eligible node matches, the group contains only REJECT.
var CLAUDE_NODE_NAMES = [];
// Use lowercase protocol names. Keep pinnedProxy.allowedNodeTypes in settings.json in sync.
var CLAUDE_NODE_TYPES = ["vless"];
var CLAUDE_PORT = 17897;
var CLAUDE_GROUP = "CLAUDE_PROXY_OR_BLOCK";
var CLAUDE_LISTENER = "claude-pinned-local";
var CLAUDE_BOOTSTRAP_DNS = "https://223.5.5.5/dns-query";
var CLAUDE_DOMAINS = [
  "claude.ai", "claude.com", "anthropic.com", "anthropic.ai",
  "claudeusercontent.com", "claudemcpcontent.com", "claudemcpclient.com",
  "claude.app", "claude.dev", "clau.de"
];
// Let Claude processes reach local services such as MCP directly. Other processes keep their existing rules.
var CLAUDE_LAN = ["127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16"];
// Match Desktop, its bundled Claude Code and standalone Claude Code installations.
// Versioned native binaries require path matching. The npm package runs as Node and relies on domain rules.
var CLAUDE_PROCESSES = [
  "PROCESS-NAME,Claude",
  "PROCESS-NAME,Claude Helper",
  "PROCESS-NAME,Claude Helper (Renderer)",
  "PROCESS-NAME,Claude Helper (GPU)",
  "PROCESS-NAME,Claude Helper (Plugin)",
  "PROCESS-PATH-REGEX,^/Applications/Claude[.]app/.*",
  "PROCESS-PATH-REGEX,^/Users/[^/]+/Applications/Claude[.]app/.*",
  "PROCESS-PATH-REGEX,^/Users/[^/]+/Library/Application Support/Claude/claude-code[^/]*/.*/claude$",
  "PROCESS-PATH-REGEX,^/Users/[^/]+/[.]local/share/claude/versions/.*",
  "PROCESS-PATH-REGEX,^/Users/[^/]+/[.]local/bin/claude$",
  "PROCESS-PATH-REGEX,^/(opt/homebrew|usr/local)/bin/claude$",
  "PROCESS-PATH-REGEX,^/(opt/homebrew|usr/local)/Caskroom/claude-code.*/claude$"
];

function claudeEligibleNodes(proxies, groups) {
  return CLAUDE_NODE_NAMES.filter(function (name, index, names) {
    if (typeof name !== "string" || !name || names.indexOf(name) !== index) return false;
    if (/^(DIRECT|REJECT|REJECT-DROP|PASS|COMPATIBLE|GLOBAL|MATCH)$/i.test(name)) return false;
    if (name === CLAUDE_GROUP || /^REPLACE_WITH_/.test(name)) return false;
    if (groups.some(function (group) { return group.name === name; })) return false;
    var matches = proxies.filter(function (node) { return node.name === name; });
    if (matches.length !== 1) return false;
    var node = matches[0];
    return CLAUDE_NODE_TYPES.indexOf(String(node.type).toLowerCase()) >= 0 && !node["dialer-proxy"];
  });
}

function claudeRules() {
  // These rules cover system proxy and TUN traffic in Rule mode.
  // The dedicated listener binds directly to its group and skips the rule table.
  var rules = [];
  CLAUDE_DOMAINS.forEach(function (domain) {
    rules.push("DOMAIN-SUFFIX," + domain + "," + CLAUDE_GROUP);
  });

  // This group disables UDP. Mihomo may try later rules if the node cannot handle UDP.
  // Reject matching UDP traffic before it reaches a profile's DIRECT or MATCH rules.
  CLAUDE_DOMAINS.forEach(function (domain) {
    rules.push("AND,((NETWORK,udp),(DOMAIN-SUFFIX," + domain + ")),REJECT");
  });

  // Local network exceptions apply only to Claude processes and must precede the process rules below.
  function any(items) {
    return "(OR,(" + items.map(function (item) { return "(" + item + ")"; }).join(",") + "))";
  }
  rules.push("AND,(" + any(CLAUDE_PROCESSES) + "," + any(CLAUDE_LAN.map(function (range) {
    return "IP-CIDR," + range + ",no-resolve";
  })) + "),DIRECT");

  CLAUDE_PROCESSES.forEach(function (target) {
    rules.push("AND,((NETWORK,udp),(" + target + ")),REJECT");
    rules.push(target + "," + CLAUDE_GROUP);
  });
  return rules;
}

function applyClaudeProtection(config) {
  var proxies = config.proxies || [];
  var groups = config["proxy-groups"] || [];
  var listeners = config.listeners || [];
  var rules = config.rules || [];
  if (![proxies, groups, listeners, rules].every(Array.isArray)) {
    throw new Error("Check the profile format. Proxies, groups, listeners and rules must all be arrays.");
  }
  if (typeof CLAUDE_PORT !== "number" || CLAUDE_PORT % 1 !== 0 || CLAUDE_PORT < 1 || CLAUDE_PORT > 65535) {
    throw new Error("CLAUDE_PORT must be an integer between 1 and 65535.");
  }
  if (proxies.some(function (node) { return node.name === CLAUDE_GROUP; })) {
    throw new Error("A node already uses the dedicated Claude group name. Resolve the name conflict first.");
  }
  var ports = ["port", "socks-port", "mixed-port", "redir-port", "tproxy-port"];
  var otherListeners = listeners.filter(function (item) { return item.name !== CLAUDE_LISTENER; });
  if (ports.some(function (key) { return Number(config[key]) === CLAUDE_PORT; }) ||
      otherListeners.some(function (item) { return Number(item.port) === CLAUDE_PORT; })) {
    throw new Error("The dedicated port is in use. Set the same free port in Clash, Claude Code and Guard.");
  }

  var nodes = claudeEligibleNodes(proxies, groups);
  var selector = {
    name: CLAUDE_GROUP,
    type: "select",
    "disable-udp": true,
    // If a refresh loses the selection, default to REJECT until the user chooses a node.
    proxies: ["REJECT"].concat(nodes)
  };
  config["proxy-groups"] = [selector].concat(groups.filter(function (group) {
    return group.name !== CLAUDE_GROUP;
  }));
  // Binding the listener to a proxy group bypasses the rule table, even in Direct or Global mode.
  config.listeners = otherListeners.concat([{
    name: CLAUDE_LISTENER, type: "mixed", listen: "127.0.0.1",
    port: CLAUDE_PORT, udp: false, proxy: CLAUDE_GROUP
  }]);

  var first = claudeRules();
  config.rules = first.concat(rules.filter(function (rule) {
    // Remove obsolete inbound rules left by earlier templates.
    return first.indexOf(rule) < 0 && String(rule).indexOf("IN-NAME," + CLAUDE_LISTENER) < 0;
  }));
  config.mode = "rule";
  config["find-process-mode"] = "always";

  var dns = config.dns || {};
  var policy = dns["nameserver-policy"] || {};
  var resolver = "https://1.1.1.1/dns-query#" + CLAUDE_GROUP;
  CLAUDE_DOMAINS.forEach(function (domain) {
    policy["+." + domain] = [resolver];
  });
  dns.enable = true;
  dns["enhanced-mode"] = "fake-ip";
  // Resolve node hostnames before the group is usable. Preserve existing resolvers.
  ["nameserver", "proxy-server-nameserver"].forEach(function (key) {
    if (!Array.isArray(dns[key]) || !dns[key].length) dns[key] = [CLAUDE_BOOTSTRAP_DNS];
  });
  dns["nameserver-policy"] = policy;
  config.dns = dns;
  return config;
}

function main(config, profileName) {
  return applyClaudeProtection(config);
}
