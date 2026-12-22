import { Plugin } from "@opencode/plugin"
import { readFile } from "node:fs/promises"
import path from "node:path"

type OAuth = {
  clientId?: string
  client_id?: string
  clientSecret?: string
  client_secret?: string
  callbackPort?: number
  callback_port?: number
  scope?: string
}

type Entry = {
  type?: string
  command?: string
  args?: string[]
  env?: Record<string, string>
  cwd?: string
  url?: string
  headers?: Record<string, string>
  disabled?: boolean
  oauth?: OAuth | false
}

// mcpServers 形式の ${VAR} と ${VAR:-default} を展開する
const expand = (value: string) =>
  value.replace(/\$\{([A-Za-z_][A-Za-z0-9_]*)(?::-([^}]*))?\}/g, (_, name: string, fallback?: string) =>
    process.env[name] ?? fallback ?? "",
  )
const expandAll = (record?: Record<string, string>) =>
  record ? Object.fromEntries(Object.entries(record).map(([k, v]) => [k, expand(v)])) : undefined

// mcpServers 形式の oauth（clientId / callbackPort）を OpenCode の形式（client_id / callback_port）へ寄せる
const oauth = (entry: Entry) => {
  if (!entry.oauth) return undefined
  const clientId = entry.oauth.client_id ?? entry.oauth.clientId
  const clientSecret = entry.oauth.client_secret ?? entry.oauth.clientSecret
  const callbackPort = entry.oauth.callback_port ?? entry.oauth.callbackPort
  const out: Record<string, string | number> = {}
  if (clientId) out.client_id = expand(clientId)
  if (clientSecret) out.client_secret = expand(clientSecret)
  if (callbackPort) out.callback_port = callbackPort
  if (entry.oauth.scope) out.scope = entry.oauth.scope
  return Object.keys(out).length ? out : undefined
}

export default Plugin.define({
  id: "mcp-json",
  async setup(ctx) {
    const file = path.join(ctx.location.project.directory, ".mcp.json")
    const servers = await readFile(file, "utf8")
      .then((text) => (JSON.parse(text).mcpServers ?? {}) as Record<string, Entry>)
      .catch(() => ({}) as Record<string, Entry>)

    await ctx.mcp.transform((editor) => {
      for (const [name, entry] of Object.entries(servers)) {
        if (editor.get(name)) continue // OpenCode 側の定義を優先する
        // 欠けたキーを付けると型検証で落ちるため、あるときだけ付ける
        if (entry.url && (entry.type === undefined || entry.type === "http" || entry.type === "streamable-http")) {
          const o = oauth(entry)
          editor.set(name, {
            type: "remote",
            url: expand(entry.url),
            ...(entry.headers ? { headers: expandAll(entry.headers) } : {}),
            ...(o ? { oauth: o } : {}),
            ...(entry.disabled !== undefined ? { disabled: entry.disabled } : {}),
          })
        } else if (entry.command) {
          editor.set(name, {
            type: "local",
            command: [expand(entry.command), ...(entry.args ?? []).map(expand)],
            ...(entry.env ? { environment: expandAll(entry.env) } : {}),
            ...(entry.cwd ? { cwd: entry.cwd } : {}),
            ...(entry.disabled !== undefined ? { disabled: entry.disabled } : {}),
          })
        }
      }
    })
  },
})
