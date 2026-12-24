Fixed: the `data` runner checked an array member by member on a field that is not a list, so `[1, 2]` passed for one
`int`. It now fails and names the row, the field and `"list": true` (#598).
