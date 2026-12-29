Changed: `validate` fails a scene that lost something, as a merge of two branches can leave it. Some games that pass today will fail.
It names, with file and line, a node whose parent is gone or stands later in the file, a change to a node that the
instanced or inherited scene no longer has, two nodes at one path (one may come from the inherited or instanced scene),
and a signal connection from or to a node that is gone. Godot only warns, or says nothing, and the next save in the
editor makes the loss permanent. To fix one, put the missing node back or remove the lines it names. The first two need
Godot 4.5 or later. A failure no longer names the kit's own `validate.gd`, or another file of the log, as its file.
