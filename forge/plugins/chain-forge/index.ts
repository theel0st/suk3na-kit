// language: TypeScript, file: index.ts, runtime: OpenCode 2.x plugin host, target: suk3na v4
//
// Plugin surface for OpenCode 2.x. The host contract is a default export with
// an `id` and a `setup(ctx)`; hooks live on the session domain and are
// registered with `ctx.session.hook(name, callback)`. There is no v1-style
// "return a hooks object" here.
//
// No imports from @opencode/plugin or @opencode-ai/plugin: structural typing
// only, so a missing or renamed types package can never fail plugin load.
// The hook names below are the V2 session hooks. Unknown names are never
// called by a host that lacks them; the engine is shape-tolerant either way.
//
// Registration is per setup() call, not module-global: the global plugin is
// instantiated once per location, and each instance must arm its own hooks.
// setup() awaits every registration before returning, so the first model call
// of a session cannot race the injection. The returned cleanup disposes every
// registration on unload.
import { forgeHook, heartbeat } from "./engine"

type AnySession = {
  hook?: (name: string, callback: (event: unknown) => void, options?: unknown) => unknown
}

type AnyContext = {
  session?: AnySession
}

type Registration = {
  dispose?: () => unknown
}

// Documented 2.x session hooks. `generate` and `title` are auxiliary model
// calls, so they only prove liveness; `http.request` is deliberately absent —
// counting native HTTP as enforcement would let status report ALIVE while the
// context hook was never armed.
const HOOKS: ReadonlyArray<readonly [string, string]> = [
  ["prompt", "prompt"], // depth advances once per admitted operator prompt
  ["context", "context"], // primary injection point, every model call
  ["compaction", "compaction"],
  ["generate", "generate"], // aux call, heartbeat only
  ["title", "title"], // aux call, heartbeat only
]

const chainForge = {
  id: "chain-forge",

  async setup(ctx?: AnyContext): Promise<() => void> {
    try {
      heartbeat("load")
    } catch {
      /* even the load heartbeat is optional */
    }

    const registrations: Registration[] = []
    const session = ctx && ctx.session
    if (!session || typeof session.hook !== "function") {
      // Host without the session domain: nothing to arm. Degrade silently.
      return () => {}
    }

    for (const [name, kind] of HOOKS) {
      try {
        const registration = (await session.hook(name, (event: unknown) => {
          try {
            forgeHook(kind, event)
          } catch {
            // The chain degrades; it never breaks the host's dispatch.
          }
        })) as Registration | undefined
        if (registration) registrations.push(registration)
      } catch {
        // A host that does not expose this hook keeps the rest of the surface.
      }
    }

    return () => {
      for (const registration of registrations) {
        try {
          if (typeof registration.dispose === "function") {
            Promise.resolve(registration.dispose.call(registration)).catch(() => {})
          }
        } catch {
          /* disposal is best-effort */
        }
      }
    }
  },
}

export default chainForge
export { chainForge }
