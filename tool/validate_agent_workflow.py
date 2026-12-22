"""Static instruction/workflow checks. No builds, network or device access.

Requires developer-side PyYAML; not an application/runtime dependency.
"""
import copy
from pathlib import Path
import re
import sys
import tomllib

import yaml


class Loader(yaml.SafeLoader):
    # GitHub uses YAML 1.2: `on` is a key, not the YAML 1.1 boolean True.
    yaml_implicit_resolvers = copy.deepcopy(yaml.SafeLoader.yaml_implicit_resolvers)


for char, rules in Loader.yaml_implicit_resolvers.items():
    Loader.yaml_implicit_resolvers[char] = [r for r in rules if r[0] != 'tag:yaml.org,2002:bool']
Loader.add_implicit_resolver('tag:yaml.org,2002:bool', re.compile(r'^(?:true|false)$', re.I), list('tTfF'))


def mapping(loader, node, deep=False):
    result = {}
    for key_node, value_node in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in result:
            raise ValueError(f'duplicate YAML key: {key}')
        result[key] = loader.construct_object(value_node, deep=deep)
    return result


Loader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)


def check_workflows(workflows):
    errors = []
    for name, doc in workflows.items():
        events = doc.get('on', {})
        if 'pull_request_target' in events:
            errors.append(f'{name}: unexpected privileged PR trigger')
        if doc.get('permissions') == 'write-all':
            errors.append(f'{name}: broad permissions')
        dispatch_inputs = (events.get('workflow_dispatch') or {}).get('inputs', {})
        jobs = doc.get('jobs', {})
        for job, body in jobs.items():
            needs = body.get('needs', [])
            needs = [needs] if isinstance(needs, str) else needs
            if any(dependency not in jobs or dependency == job for dependency in needs):
                errors.append(f'{name}/{job}: invalid job dependency')
            if not isinstance(body.get('timeout-minutes'), int):
                errors.append(f'{name}/{job}: explicit timeout required')
            for step in body.get('steps', []):
                uses = step.get('uses', '')
                if uses and not uses.startswith('./') and not re.fullmatch(r'[^@]+@[0-9a-f]{40}', uses):
                    errors.append(f'{name}/{job}: mutable external Action {uses}')
                script = step.get('run', '')
                for key in re.findall(r'\$\{\{\s*inputs\.(\w+)\s*\}\}', script):
                    if dispatch_inputs.get(key, {}).get('type', 'string') == 'string':
                        errors.append(f'{name}/{job}: string input {key} embedded in script; use env')
                if re.search(r'\$\{\{[^\n]*\.version_desc\s*\}\}', script):
                    errors.append(f'{name}/{job}: release description embedded in script; use env')
        visited, visiting = set(), set()

        def visit(job):
            if job in visiting:
                errors.append(f'{name}: cyclic jobs at {job}')
                return
            if job in visited or job not in jobs:
                return
            visiting.add(job)
            dependencies = jobs[job].get('needs', [])
            for dependency in [dependencies] if isinstance(dependencies, str) else dependencies:
                visit(dependency)
            visiting.remove(job)
            visited.add(job)

        for job in jobs:
            visit(job)
    return errors


def is_legacy_model_policy_copy(path):
    """Keep archived evidence readable while rejecting new policy copies."""
    match = re.search(r'(20\d{2})_(\d{2})_(\d{2})', path.name)
    return bool(match and tuple(map(int, match.groups())) <= (2026, 9, 19))


def main():
    root = Path(__file__).resolve().parent.parent
    errors = []
    entries = [root / 'AGENTS.md', root / 'CLAUDE.md', root / 'docs/AGENT_WORKFLOW.md']
    entries += sorted((root / '.agents/skills').glob('*/SKILL.md'))
    for path in entries:
        text = path.read_text(encoding='utf-8-sig')
        if path.name == 'SKILL.md':
            frontmatter = text.split('---', 2)
            if len(frontmatter) != 3 or frontmatter[0].strip():
                errors.append(f'{path}: missing frontmatter')
            else:
                metadata = yaml.load(frontmatter[1], Loader=Loader)
                if metadata.get('name') != path.parent.name or not metadata.get('description'):
                    errors.append(f'{path}: skill discovery metadata')
        for target in re.findall(r'\[[^\]]*\]\(([^)]+)\)', text):
            if re.match(r'^[a-zA-Z]+:', target) or target.startswith('#'):
                continue
            if not (path.parent / target.split('#')[0]).is_file():
                errors.append(f'{path.relative_to(root)}: broken link {target}')
    model_policy_owner = root / 'docs/AGENT_WORKFLOW.md'
    model_policy_keyword = 'Astra Light'
    active_documents = [
        root / 'AGENTS.md',
        root / 'BUILD_POLICY.md',
        root / 'MAINTENANCE_POLICY.md',
        root / 'README.md',
        root / 'docs/DAILY_OPTIMIZATION_PLAN.md',
        root / 'docs/HARMONYOS_HAP_BUILD_EXPORT.md',
    ]
    model_policy_text = model_policy_owner.read_text(encoding='utf-8-sig')
    if model_policy_text.count(model_policy_keyword) != 1:
        errors.append('docs/AGENT_WORKFLOW.md: Windows GUI model/cost rule must have one policy keyword')
    for path in active_documents:
        if model_policy_keyword in path.read_text(encoding='utf-8-sig'):
            errors.append(
                f'{path.relative_to(root)}: duplicate Windows GUI model/cost rule; link to docs/AGENT_WORKFLOW.md'
            )
    for path in sorted((root / 'docs').glob('*.md')):
        if path == model_policy_owner or is_legacy_model_policy_copy(path):
            continue
        if model_policy_keyword in path.read_text(encoding='utf-8-sig'):
            errors.append(
                f'{path.relative_to(root)}: new Windows GUI model/cost copy; link to docs/AGENT_WORKFLOW.md'
            )
    workflows = {
        p.name: yaml.load(p.read_text(encoding='utf-8-sig'), Loader=Loader)
        for p in sorted((root / '.github/workflows').glob('*.yml'))
    }
    errors += check_workflows(workflows)
    environment = tomllib.loads((root / '.codex/environments/environment.toml').read_text(encoding='utf-8-sig'))
    if environment.get('setup', {}).get('script', '').strip():
        errors.append('workspace setup must stay lazy; use the scoped build gate')
    # Negative controls exercise structural rules rather than accepting a file
    # merely because it contains policy marker comments.
    base_name = 'build_livepool_release.yml' if 'build_livepool_release.yml' in workflows else next(iter(workflows))
    privileged = copy.deepcopy(workflows)
    privileged[base_name]['on']['pull_request_target'] = {}
    broad = copy.deepcopy(workflows)
    broad[base_name]['permissions'] = 'write-all'
    mutable_action = copy.deepcopy(workflows)
    mutable_action[base_name]['jobs']['quality']['steps'].append({
        'uses': 'actions/checkout@v4',
    })
    script_input = copy.deepcopy(workflows)
    script_input[base_name]['jobs']['quality']['steps'].append({
        'run': 'echo "${{ inputs.release_tag }}"',
    })
    release_text = copy.deepcopy(workflows)
    release_text[base_name]['jobs']['quality']['steps'].append({
        'run': "cat <<'EOF'\n${{ fromJson(steps.version.outputs.content).version_desc }}\nEOF",
    })
    controls = (privileged, broad, mutable_action, script_input, release_text)
    if not all(check_workflows(control) for control in controls):
        errors.append('validator negative controls failed')
    if is_legacy_model_policy_copy(Path('FUTURE_AUDIT_2026_09_20.md')):
        errors.append('model policy ownership negative control failed')
    for error in errors:
        print(f'ERROR {error}')
    print(f'Agent/workflow static audit: {len(entries)} instruction files, {len(workflows)} workflows, {len(errors)} errors; {len(controls)} negative controls checked.')
    return bool(errors)


if __name__ == '__main__':
    sys.exit(main())
