using Godot;

public partial class Enemy : Node2D
{
    private Color _tint = new Color(1f, 0f, 0f);
    private Color _hex = Color.FromHtml("#00ff00");
    private Color _white = Colors.White;
    private Color _short = new(0.2f, 0.4f, 0.6f);
    private Color _packed = new Color(0xff0000ff);
    private Color _fade = new Color(1f, 1f, 1f, 0.5f);

    public override void _Ready()
    {
        Modulate = new Color(_tint.R, _tint.G, _tint.B, 0.5f);
        GD.Print("new Color(1f, 0f, 0f)"); // new Color(0f, 1f, 0f)
    }
}
