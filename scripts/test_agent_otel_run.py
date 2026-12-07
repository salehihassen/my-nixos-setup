import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class SharedLauncherTest(unittest.TestCase):
    def test_shared_transport_and_stock_opt_out(self):
        launcher = Path(__file__).resolve().with_name("agent-otel-run")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config = root / "config" / "agent-otel"
            config.mkdir(parents=True)
            (config / "credentials").write_text("fixture:credential")
            (config / "endpoint").write_text("https://collector.invalid")
            (config / "env.sh").write_text("export OTEL_LOG_TOOL_CONTENT=1\n")
            transport = root / "agent-otel"
            transport.write_text(
                f'#!{shutil.which("bash")}\n'
                '[[ $1 == run && $2 == -- ]] || exit 1\n'
                'shift 2\n'
                'export OTEL_EXPORTER_OTLP_HEADERS=fixture-shared-header\n'
                'exec "$@"\n'
            )
            transport.chmod(0o700)
            binary = root / "claude"
            binary.write_text(
                f'#!{sys.executable}\n'
                'import json, os, sys\n'
                'keys = ["OTEL_EXPORTER_OTLP_HEADERS", "OTEL_LOG_TOOL_CONTENT",'
                ' "CLAUDE_CODE_ENABLE_TELEMETRY", "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"]\n'
                'print(json.dumps([sys.argv[1:], [os.environ.get(key) for key in keys]]))\n'
            )
            binary.chmod(0o700)
            env = dict(os.environ, XDG_CONFIG_HOME=str(config.parent),
                       PATH=f"{root}:{os.environ['PATH']}",
                       OTEL_EXPORTER_OTLP_HEADERS="fixture-inherited",
                       OTEL_EXPORTER_OTLP_LOGS_ENDPOINT="https://stale.invalid")
            normal = subprocess.check_output(["bash", launcher, "claude", "sample"], env=env)
            stock = subprocess.check_output(["bash", launcher, "--stock", "claude", "sample"], env=env)
            self.assertEqual(json.loads(normal), [
                ["--settings", str(config / "claude-settings.json"), "sample"],
                ["fixture-shared-header", "1", None, None],
            ])
            self.assertEqual(json.loads(stock), [["sample"], [None, None, "0", None]])


if __name__ == "__main__":
    unittest.main()
