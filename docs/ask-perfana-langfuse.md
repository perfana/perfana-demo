# Measure Ask Perfana's token usage with Langfuse

[Langfuse](https://langfuse.com) shows what each **Ask Perfana** answer costs: the tokens of every model call, cached ones apart, and which tools the agent called. It is optional and only for this demo. Perfana itself sends standard OpenTelemetry traces and does not depend on Langfuse.

It needs Perfana 0.2.97.207 or later.

## Start it

```sh
./start.sh --langfuse        # or ./init-demo.sh --langfuse on a new environment
```

1. In Perfana, set a model for Ask Perfana under **Settings → Organizations → Demo → Settings → AI agent**, if you have not done so.
2. Open a test run, ask a question and wait for the answer.
3. Open <http://localhost:3005>, sign in as `admin@perfana.io` / `Perfana1!` and select **Tracing**. A trace appears within about ten seconds.

`./start.sh` without the flag turns the tracing off again. The collected traces stay until `./clean.sh`.

Running Perfana locally with `./start-infra.sh --langfuse`? Set these on your own API process:

```sh
export AGENT_TRACING_ENABLED=true
export AGENT_TRACING_RECORD_CONTENT=true
export OTEL_EXPORTER_OTLP_TRACES_ENDPOINT=http://localhost:3005/api/public/otel/v1/traces
export OTEL_EXPORTER_OTLP_TRACES_HEADERS="Authorization=Basic%20cGstbGYtcGVyZmFuYS1kZW1vOnNrLWxmLXBlcmZhbmEtZGVtbw==,x-langfuse-ingestion-version=4"
```

## What you see

- **Trace**: one answer, named `invoke_agent ask-perfana`.
- **Session**: one conversation, so you can see how the tokens grow with each question. **New conversation** in Perfana starts a new session.
- **chat …**: one model call, with input, cached input, cache writes, output and cost.
- **Tool name**, such as `get_test_run`: one tool call, with its arguments and its result.

Every item has `perfana.test_run_id` in its metadata.

## Where to look for savings

- **A large tool result.** It is sent again with every later model call in the same answer. Compare the input tokens of the model call before and after the tool.
- **Many model calls for one question.** The agent is searching. Its instructions or a skill can point it to the right tool sooner.
- **No cached input from the second model call on.** The instructions and tool definitions are the same in every call. As of 0.2.97.207 Perfana does not ask Anthropic to cache them when you use an API key; Claude Code does so itself.

## API key or Claude subscription

| | Model provider API key | Claude subscription (Claude Code) |
|:--|:--|:--|
| Tokens | per model call | one total per answer |
| Tool calls | yes | yes |
| Cost | yes | only with a full model name such as `claude-sonnet-5-5`, not `sonnet`; it is what the API would have charged |

With a subscription, Claude Code makes the model calls itself and reports only their total. Use an API key to find out which step is expensive.

## Good to know

- The demo records prompts, answers and tool results. Set `AGENT_TRACING_RECORD_CONTENT=false` before `./start.sh --langfuse` to send only names, tokens and timings.
- Langfuse calculates the cost from its own price list. Compare a few answers with your provider's bill before you rely on the amounts.
- The passwords and keys are fixed demo values, and Langfuse listens on this computer only.
