Fixed: a flow's `contains` never found a whole number in a text (`"contains": 12` in `12 coins`), because it looked for
`12.0`; messages now show the number as the flow has it too (#600).
