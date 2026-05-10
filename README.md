# godot-syphon
Godot Syphon Addon via GDExtension  
Only Forward+ rendering (Metal) is supported.  

# Build
```
git clone --recursive https://github.com/buresu/godot-syphon.git
cd godot-syphon
mkdir build && cd build
cmake .. -DCMAKE_BUILD_TYPE=[Debug|Release]
cmake --build . --target install
```

# License
MIT License

# Known issues
- Dynamic switching to output viewport texture results in an empty texture.
