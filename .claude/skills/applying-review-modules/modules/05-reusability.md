---
module: reusability
applies_to: changed solution instructions, scripts and configuration
owner: Solutions maintainers
guideline: https://github.com/nebius/nebius-solutions-library/blob/main/README.md
---

# Reusability

### REU-2 | active | suggestion

Trace from the documented working directory through scripts, prerequisites, generated files and environment. Cite the first failing command and missing step. A wrapper may initialize resources. Use regression only for a previously working setup that breaks without migration guidance. Mark uncertain evidence unverified. Trace documented choices to actual use and reuse inputs. Route regions, images and private IDs to their specific rules.

Pass: A wrapper initializes before deploying.

Check: A new quickstart reads a file before the documented generation step.
