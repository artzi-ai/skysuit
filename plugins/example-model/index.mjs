// The example model plugin — a real `kind: "model"` plugin: an id and a create(options?)
// returning a ModelProvider. The host passes { model, baseUrl, env, fetchImpl } in options
// (see docs/PLUGIN-SPOTS.md § Adding a model).
export const id = "example-echo";

export function create(options = {}) {
  const model = typeof options.model === "string" && options.model ? options.model : "default";
  return {
    id,
    label: `Example echo (${model})`,
    isConfigured: () => true,
    async complete(request) {
      const last = request.messages[request.messages.length - 1];
      return { text: `echo: ${last ? last.content : ""}` };
    },
  };
}
