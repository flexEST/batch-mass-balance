# Batch Mass Balance

Reconcile reported material weights by lot and production stage before closing a batch. Compare the total going in with accepted output, planned waste and documented scrap. Check product yield against its target independently: a batch can account for all its material and still produce less than planned.

## Run

Requires Perl 5.30+ and the included core modules. No dependencies, network access, or database.

    perl bin/batch-mass-balance examples/production.json
    perl bin/batch-mass-balance --json examples/production.json
    prove -v t

The synthetic example returns **1** deliberately. MIX-104's blend balances; its packing stage has **600 g unaccounted for** and misses its yield target. MIX-105's blend has no scrap measurement, so its residual is **unknown**, even though its yield passes. The tool never treats missing weight as zero.

## Prepare an input

Supply UTF-8 JSON with a top-level `stages` array. Each entry has a unique `lot` and `stage` combination and these fields:

| Field | Meaning |
| --- | --- |
| `measurements` | Four arrays: `inputs`, `outputs`, `planned_waste`, `scrap`. Each item is an `id` and a `mass`. |
| `balance_tolerance` | Maximum absolute residual, inclusive, as a mass object. |
| `yield_target_bps` | Target accepted output divided by input, in basis points (100 bp = 1%). |
| `yield_tolerance_bps` | Allowed distance from yield target in basis points, inclusive. |

For a mass object, use an `amount` decimal string and a `unit` of `mg`, `g` or `kg`; for example, `{"amount":"1.250","unit":"kg"}`. Values must convert exactly to integer milligrams. The CLI rejects unsupported precision or malformed measurements rather than rounding. Measurement IDs must be unique within a stage. At least one input item is required; use an empty array to declare no items in other categories, and a listed item with mass `null` to declare a missing measurement. Use documented quantities for planned waste; if you enter estimates, the calculated residual is relative to those estimates.

## Read the output

- **Residual:** input minus accepted output, planned waste and scrap. Positive means missing material; negative means recorded quantities exceed input. Any unknown measurement makes the closure residual unknown.
- **Yield:** accepted output divided by input. Yield checks use exact ratios; displayed basis points are floored. A missing input or output prevents the yield check, and a zero input is reported separately.
- **Exit 0:** all lot/stages pass both checks. **Exit 1:** variance or an unevaluable check. **Exit 2:** invalid arguments or input (no partial report).

Each stage stands alone; this is not a material genealogy or transfer-matching system. It checks the records supplied and makes no claim about unrecorded events or measurement quality. All example values are synthetic.

MIT licensed.
