#include "../portal_navigation_policy.h"

#include <cassert>

// Standalone test: c++ -std=c++20 portal_navigation_policy_test.cc && ./a.out
int main() {
  using portal_navigation::PermitsHttps;
  using portal_navigation::UpgradeHttp;

  assert(PermitsHttps(L"https://AUTHSERVER.hainanu.edu.cn:443/cas/login"));
  assert(PermitsHttps(L"https://ehall.hainanu.edu.cn/start?x=1#tab"));
  assert(PermitsHttps(L"https://jxgl.hainanu.edu.cn/jsxsd/"));
  assert(!PermitsHttps(L"http://ehall.hainanu.edu.cn/login"));
  assert(!PermitsHttps(L"https://ehall.hainanu.edu.cn:8443/"));
  assert(!PermitsHttps(L"https://ehall.hainanu.edu.cn.evil.example/"));
  assert(!PermitsHttps(L"https://ehall.hainanu.edu.cn@evil.example/"));
  assert(!PermitsHttps(L"https://evil.example@ehall.hainanu.edu.cn/"));
  assert(!PermitsHttps(L"https://ehall.hainanu.edu.cn\\@evil.example/"));
  assert(!PermitsHttps(L"file:///login.html"));

  assert(UpgradeHttp(L"HTTP://ehall.hainanu.edu.cn:80/start?q=1#tab") ==
         L"https://ehall.hainanu.edu.cn/start?q=1#tab");
  assert(UpgradeHttp(L"http://authserver.hainanu.edu.cn/login") ==
         L"https://authserver.hainanu.edu.cn/login");
  assert(UpgradeHttp(L"http://jxgl.hainanu.edu.cn:8080/").empty());
  assert(UpgradeHttp(L"http://ehall.hainanu.edu.cn.example.org/").empty());
  assert(UpgradeHttp(L"http://user@ehall.hainanu.edu.cn/").empty());
  assert(UpgradeHttp(L"https://ehall.hainanu.edu.cn/").empty());
}
