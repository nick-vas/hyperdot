using Example.Core.Determinism;
using Godot;

/// <summary>SG Physics 2D bodies behind the kit's own interface. SG has no C# classes, so every access is by name.</summary>
public sealed class SgSim : IDeterministic<long[], int>
{
    const long One = 65536;
    readonly Node2D[] _bodies;
    readonly long[] _vel;
    readonly GodotObject _fixed = Engine.GetSingleton("SGFixed");
    public int Hits { get; private set; }

    public SgSim(Node parent, int count)
    {
        _bodies = new Node2D[count];
        _vel = new long[count * 2];
        for (int i = 0; i < count; i++)
        {
            var body = (Node2D)ClassDB.Instantiate("SGCharacterBody2D");
            var shape = (Node2D)ClassDB.Instantiate("SGCollisionShape2D");
            var circle = (Resource)ClassDB.Instantiate("SGCircleShape2D");
            circle.Set("radius", 8 * One);
            shape.Set("shape", circle);
            body.AddChild(shape);
            parent.AddChild(body);
            body.Set("fixed_position_x", i % 10 * 30 * One);
            body.Set("fixed_position_y", i / 10 * 30 * One);
            body.Call("sync_to_physics_engine");
            _bodies[i] = body;
            _vel[i * 2] = (i * 7 % 5 - 2) * One;
            _vel[i * 2 + 1] = (i * 11 % 7 - 3) * One;
        }
    }

    public void Step(int input)
    {
        _vel[0] = input * One;
        for (int i = 0; i < _bodies.Length; i++)
        {
            var hit = _bodies[i].Call("move_and_collide", _fixed.Call("vector2", _vel[i * 2], _vel[i * 2 + 1]));
            if (hit.VariantType != Variant.Type.Object || hit.AsGodotObject() is null) continue;
            Hits++;
            _vel[i * 2] = -_vel[i * 2];
            _vel[i * 2 + 1] = -_vel[i * 2 + 1];
        }
    }

    public long[] Save()
    {
        var s = new long[_bodies.Length * 4];
        for (int i = 0; i < _bodies.Length; i++)
        {
            s[i * 4] = _bodies[i].Get("fixed_position_x").AsInt64();
            s[i * 4 + 1] = _bodies[i].Get("fixed_position_y").AsInt64();
            s[i * 4 + 2] = _vel[i * 2];
            s[i * 4 + 3] = _vel[i * 2 + 1];
        }
        return s;
    }

    public void Load(long[] s)
    {
        for (int i = 0; i < _bodies.Length; i++)
        {
            _bodies[i].Set("fixed_position_x", s[i * 4]);
            _bodies[i].Set("fixed_position_y", s[i * 4 + 1]);
            _bodies[i].Call("sync_to_physics_engine");
            _vel[i * 2] = s[i * 4 + 2];
            _vel[i * 2 + 1] = s[i * 4 + 3];
        }
    }

    public ulong Checksum()
    {
        ulong h = 14695981039346656037;
        foreach (long v in Save()) h = DeterminismCheck.Fnv1a(h, v);
        return h;
    }
}
