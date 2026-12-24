Fixed: a flow's `contains` never found a whole number in a text (`"contains": 12` in `12 coins`), because it looked for
`12.0`; its message now shows the number so too (#600).
