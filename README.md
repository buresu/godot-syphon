# godot-syphon
Godot Syphon Addon via GDExtension  
Only Forward+ rendering (Metal) is supported.  

# Build
```
git clone --recursive https://github.com/buresu/godot-syphon.git
cd godot-syphon
mkdir build && cd build
cmake -G "Visual Studio 18 2026" ..
cmake --build . --config [Debug|Release] --target install
```

# License
MIT License

# Known issues
- Dynamic switching to output viewport texture results in an empty texture.
