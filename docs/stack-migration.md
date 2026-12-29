# Stack Migration

One-off runbook for splitting the single `homelab` state into `homelab/cloud`,
`homelab/lan` and `homelab/clusters`. Delete it with `scripts/migrate_stacks.sh`
and the `migrate:stacks` task once every plan is clean.

Resource addresses don't change, so no `moved` blocks are needed. The script
only reads the `homelab` state; the new states hold copies of its resources.

## Before Starting

- Stop applying from any checkout that still has the single root. Both states
  would manage the same resources.
- Run everything below from a checkout of the split, in order.

## Steps

1. Initialise the new backends:

   ```shell
   mise run init
   ```

2. Check the split without writing anything. It fails if a resource is unmapped,
   duplicated or altered:

   ```shell
   mise run migrate:stacks
   ```

3. Back up the `homelab` state to `${XDG_STATE_HOME:-~/.local/state}/homelab/`
   and push the three new states. Rerunning skips stacks already pushed:

   ```shell
   mise run migrate:stacks --push
   ```

4. Plan `cloud`. Expect new outputs and no resource changes, then apply to save
   the outputs that the other stacks read:

   ```shell
   mise run plan cloud
   mise run apply cloud
   ```

5. Repeat for `lan`, which saves one output:

   ```shell
   mise run plan lan
   mise run apply lan
   ```

6. Repeat for `clusters`, which saves the `clusters` output:

   ```shell
   mise run plan clusters
   mise run apply clusters
   ```

7. Confirm that every stack reports no changes:

   ```shell
   mise run plan
   ```

Stop at any plan that creates, replaces or destroys a resource.

## Rolling Back

The `homelab` state stays valid until a new stack changes a resource. Before
then, return to the single-root commit and delete the three new state objects.
Afterwards, fix forward.

## Afterwards

Delete the local backup and the `homelab/default.tfstate` object, which both
contain secrets, once you no longer need to roll back.
