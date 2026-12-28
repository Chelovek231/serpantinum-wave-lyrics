import QtQuick
import "qs:@/qs/WindowRegistry.js" as Registry

QtObject {
    function surfaces() {
        return Registry.SURFACES;
    }
}
