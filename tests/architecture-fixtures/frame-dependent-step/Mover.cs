using Godot;

public partial class Mover : Node3D
{
    [Export] public float Speed { get; set; } = 0.1f;

    public override void _Process(double delta)
    {
        RotateY(0.05f); // flagged
        Position += new Vector3(0.1f, 0f, 0f); // flagged
        Position += Vector3.Right * Speed; // flagged
        if (Input.IsActionPressed("ui_right"))
        {
            Position += Vector3.Right; // flagged
        }
        if (Position.X > 100f)
        {
            Position += new Vector3(-200f, 0f, 0f);
        }
        Position += Vector3.Right * Speed * (float)delta;
        RotateY(0.5f * (float)delta);
    }
}
