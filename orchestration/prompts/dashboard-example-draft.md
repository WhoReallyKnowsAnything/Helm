## Example Draft

```markdown
### Task: Add email validation to registration form

**Project path:** `src/auth/register.ts`, `src/auth/register.test.ts`
**State-file pointer:** `docs/registration-validation.md`
**Goal:** Implement email validation that checks common invalid patterns and displays user-friendly errors on registration. Done when: validation rejects invalid addresses, passes valid RFC 5322 addresses, integration test confirms form displays error message on bad input, all existing tests pass.
**Known context:** Form layer uses Zod for schema validation. The auth module already has a constants file for regex patterns. See PLAN.md § Validation Strategy for the decided-upon approach.
**Numbered approach:**
  1. Write tests (RED) for valid/invalid email patterns
  2. Implement validator function (GREEN) — make tests pass
  3. Integrate into Zod schema and test end-to-end
  4. Run full auth test suite to verify no regressions
**Worktree-isolation note:** Don't edit shared files in place; create a feature branch or local worktree for this task.
**Coordination footer:** Unblocks registration flow. No external dependencies. Pairs with: registration error-message component task.
**Escalation channel:** <field 9's required text, copied into the draft word for word>
**Depends on:** None
**Model:** opus, effort: medium
```
