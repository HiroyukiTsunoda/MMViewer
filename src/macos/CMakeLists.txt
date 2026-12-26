set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0" CACHE STRING "対応するmacOSの下限")
add_library(md4c STATIC vendor/md4c/md4c.c vendor/md4c/md4c-html.c vendor/md4c/entity.c)
target_include_directories(md4c PUBLIC vendor/md4c)
add_library(mmmac STATIC src/macos/Core.mm src/macos/Web.mm src/macos/Instance.mm)
target_include_directories(mmmac PUBLIC src/macos)
target_compile_options(mmmac PRIVATE -fobjc-arc -Wall -Wextra -Wno-unused-parameter)
target_link_libraries(mmmac PUBLIC md4c "-framework Cocoa" "-framework WebKit")
set(MAC_RESOURCES
  src/macos/resources/AppIcon.icns
  src/macos/resources/viewer.css src/macos/resources/viewer.js
  src/macos/resources/mermaid-bridge.js
  vendor/mermaid/index.html vendor/mermaid/renderer.js
  vendor/mermaid/THIRD_PARTY_NOTICES.txt vendor/mermaid/VERSION.txt vendor/md4c/LICENSE.md)
set_source_files_properties(${MAC_RESOURCES} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_executable(MMViewer MACOSX_BUNDLE src/macos/App.mm ${MAC_RESOURCES})
target_compile_options(MMViewer PRIVATE -fobjc-arc -Wall -Wextra -Wno-unused-parameter)
target_link_libraries(MMViewer PRIVATE mmmac "-framework CoreServices" "-framework UniformTypeIdentifiers")
set_target_properties(MMViewer PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/src/macos/Info.plist"
  MACOSX_BUNDLE_BUNDLE_NAME MMViewer
  MACOSX_BUNDLE_GUI_IDENTIFIER jp.hiroyukitsunoda.MMViewer
  MACOSX_BUNDLE_SHORT_VERSION_STRING "0.1.0"
  MACOSX_BUNDLE_BUNDLE_VERSION "1")
include(CTest)
if(BUILD_TESTING)
  add_executable(mac_core_tests tests/macos/CoreTests.mm)
  target_compile_options(mac_core_tests PRIVATE -fobjc-arc -Wall -Wextra -Wno-unused-parameter)
  target_link_libraries(mac_core_tests PRIVATE mmmac)
  add_test(NAME mac_core COMMAND mac_core_tests)
  add_executable(mac_web_tests MACOSX_BUNDLE tests/macos/WebTests.mm ${MAC_RESOURCES})
  target_compile_options(mac_web_tests PRIVATE -fobjc-arc -Wall -Wextra -Wno-unused-parameter)
  target_link_libraries(mac_web_tests PRIVATE mmmac)
  add_test(NAME mac_web COMMAND mac_web_tests)
  add_executable(mac_app_tests MACOSX_BUNDLE tests/macos/AppTests.mm ${MAC_RESOURCES})
  target_compile_options(mac_app_tests PRIVATE -fobjc-arc -Wall -Wextra -Wno-unused-parameter)
  target_link_libraries(mac_app_tests PRIVATE mmmac "-framework CoreServices" "-framework UniformTypeIdentifiers")
  add_test(NAME mac_app COMMAND mac_app_tests)
  set_tests_properties(mac_app PROPERTIES TIMEOUT 60)
  set_tests_properties(mac_core PROPERTIES TIMEOUT 30)
  set_tests_properties(mac_web PROPERTIES TIMEOUT 120)
endif()
