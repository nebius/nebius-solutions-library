# Changing review rules

Add a Markdown file to `modules/` with a unique module name, scope, responsible owner
and guideline URL in the header. Each rule inherits that owner and guideline. Follow
the existing heading format `### ID | state | level`. State is active, advisory or paused.
Levels are blocker, suggestion, nit or validation. Advisory items appear in Validation
without affecting counts. Paused checks stay silent across both passes.

Describe the evidence, exceptions and remedy. Add a sanitized Pass and Check pair and
replay it with the offline tests. For validation-only rules describe what to record.
Use no real customer data or secret fragments. Register a mandatory module in
`policy.py` so its removal fails closed. Other modules are discovered automatically.
Only rules merged into the trusted commit apply to a production run.
