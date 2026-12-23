using Godot;

public partial class Hud : Node2D
{
    public override void _Ready()
    {
        var a = GetNodeOrNull<Node>("../../HUD"); // flagged
        var b = GetNode("../../HUD"); // flagged
        var c = GetParent<Node2D>().GetParent(); // flagged
        var d = GetNode("../HUD"); // not GetNode("../../HUD")
        /* GetNode("../../HUD") */
        GD.Print("// ", GetNode("../../HUD")); // flagged
    }
}
