using Godot;
public partial class Names : Node2D {
    const string DefaultPath = "res://d.cfg";
    void Save(string defaultPath) {
        new ConfigFile().Save(defaultPath);
#if TOOLS
        new ConfigFile().Save("res://t.cfg");
#else
        new ConfigFile().Save("res://BAD1.cfg");
#endif
        new ConfigFile().Save(DefaultPath); // BAD2
    }
    public override void _Process(double delta) {
        Position = new Vector2(Position.X + 2f, Position.Y);
        Rotate(0.1f); // BAD
        Vector2 offset = Vector2.Zero, scale = Vector2.One;
        offset += new Vector2(4, 4);
        scale += new Vector2(4, 4);
    }
}
