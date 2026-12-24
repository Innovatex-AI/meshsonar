# Makes a small Xcode project with one UI test target that drives an installed app from the outside, by bundle id. The app's own
# project is not touched, so the test runs against exactly the app that was installed. usage: ruby project.rb OUT_DIR
require 'xcodeproj'
out = ARGV.fetch(0)
project = Xcodeproj::Project.new(File.join(out, 'CoreFlows.xcodeproj'))
target = project.new_target(:ui_test_bundle, 'CoreFlows', :ios, '18.0')
target.add_file_references([project.main_group.new_file(File.join(__dir__, 'CoreFlows.swift'))])
target.build_configurations.each do |c|
  c.build_settings.merge!('PRODUCT_BUNDLE_IDENTIFIER' => 'com.meshsonar.coreflows', 'GENERATE_INFOPLIST_FILE' => 'YES',
                          'SWIFT_VERSION' => '5.0', 'CODE_SIGNING_ALLOWED' => 'NO', 'TARGETED_DEVICE_FAMILY' => '1,2')
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_test_target(target)
scheme.save_as(project.path, 'CoreFlows')
