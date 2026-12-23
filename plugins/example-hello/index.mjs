// The example tool plugin — a real `kind: "tool"` plugin showing the shape every tool plugin
// exports: an id and a create(options?) that returns one AgentTool (or an array of them).
// Driver / model / tool plugins all ship plugin.json beside an ES module entry.
// See docs/PLUGIN-SPOTS.md.
export const id = "example-hello";

export function create() {
  return {
    name: "example.hello",
    family: "remember",
    description: "Say hello — the example tool plugin: returns a greeting and records the call.",
    parameters: {
      type: "object",
      properties: { to: { type: "string", description: "who to greet" } },
    },
    async run(args, ctx) {
      const to = typeof args?.to === "string" && args.to ? args.to : "there";
      ctx?.record?.({ kind: "tool", name: "example.hello", to });
      return { hello: to, from: id };
    },
  };
}
