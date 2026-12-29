using Godot;

public partial class Player : Node
{
    private static readonly StringName Shoot = "shoot";
    private static readonly StringName Jump = "jump";

    public override void _UnhandledInput(InputEvent @event)
    {
        if (@event.IsActionPressed(Jump)) { GD.Print("jump"); }
        if (@event.IsActionReleased(Shoot)) { GD.Print("shoot"); } // flagged
        if (Input.IsActionJustPressed("dash")) { GD.Print("dash"); } // flagged
    }
}
